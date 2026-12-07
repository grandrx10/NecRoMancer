--!strict
-- The server's table of every unit and villager, stored as plain data, plus a
-- spatial hash for neighbour lookups and wall collision helpers.
-- The only Instances are wall Parts (so walls physically block necromancers).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)

local State = Snapshot.State
local Kind = Snapshot.Kind

export type Command = "follow" | "guard" | "cursor"

-- Army-wide multipliers from stat points (1 = no bonus).
export type Mods = {
	damage: number,
	health: number,
	speed: number,
	regen: number, -- regeneration rate multiplier (shortens the regen interval)
	attackSpeed: number,
}

export type Owner = {
	id: number,
	player: Player?,
	x: number,
	z: number,
	active: boolean, -- false while the necromancer has no character
	units: { Unit },
	command: Command,
	ax: number, -- guard / cursor anchor
	az: number,
	mods: Mods,
	npc: boolean, -- a roaming soldier group (no player)
}

export type Unit = {
	id: number,
	kind: number,
	owner: Owner?, -- nil for villagers; kept after death so snapshots stay correct
	x: number,
	z: number,
	vx: number,
	vz: number,
	hp: number,
	maxHp: number,
	baseHp: number, -- max HP before stat bonuses
	state: number,
	slot: number, -- index in owner.units; 0 when not in an army (villager or dead)
	index: number, -- index in Units.list
	riseUntil: number, -- os.clock() time the summon rise ends
	deadAt: number, -- os.clock() time of death, 0 while alive

	-- Combat (army units). Set by CombatService, read by ArmyService movement.
	target: Unit?,
	targetPlayer: Player?,
	hasTarget: boolean,
	tx: number, -- target position this tick
	tz: number,
	inRange: boolean,
	attackTimer: number,
	chargeUntil: number, -- wizards: fireball launches at this time, 0 when not charging
	returning: boolean, -- leashed: heading home, ignoring hostiles
	regenTimer: number, -- seconds toward the next regeneration tick

	-- Status effects (any unit, villagers included).
	slowUntil: number, -- os.clock() the ice slow wears off (0 = not slowed)
	burnUntil: number, -- os.clock() the burn ends (0 = not burning)
	burnDps: number,
	burnBy: Owner?, -- credited with burn kills

	-- Walls only: segment end points and the physical Part.
	ax: number,
	az: number,
	bx: number,
	bz: number,
	part: BasePart?,
}

local Units = {}

Units.list = {} :: { Unit }
Units.byId = {} :: { [number]: Unit }
Units.walls = {} :: { Unit }

local MAX_ID = 65535
local lastId = 0

-- Ids cycle through the whole u16 range before reuse, so a client never
-- mistakes a new unit for a recently dead one.
local function allocateId(): number?
	for _ = 1, MAX_ID do
		lastId = lastId % MAX_ID + 1
		if Units.byId[lastId] == nil then
			return lastId
		end
	end
	return nil
end

local function syncArmyCount(owner: Owner)
	if owner.player then
		owner.player:SetAttribute("ArmyCount", #owner.units)
	end
end

-- Takes a unit out of its owner's army list (it keeps unit.owner).
local function detach(unit: Unit)
	local owner = unit.owner
	if not owner or unit.slot == 0 then
		return
	end
	local units = owner.units
	local lastOwned = units[#units]
	units[unit.slot] = lastOwned
	lastOwned.slot = unit.slot
	units[#units] = nil
	unit.slot = 0
	syncArmyCount(owner)
end

local function removeWall(unit: Unit)
	local i = table.find(Units.walls, unit)
	if i then
		table.remove(Units.walls, i)
	end
	if unit.part then
		unit.part:Destroy()
		unit.part = nil
	end
end

function Units.create(kind: number, owner: Owner?, x: number, z: number, hp: number): Unit?
	local id = allocateId()
	if not id then
		return nil
	end
	local unit: Unit = {
		id = id,
		kind = kind,
		owner = owner,
		x = x,
		z = z,
		vx = 0,
		vz = 0,
		hp = hp,
		maxHp = hp,
		baseHp = hp,
		state = State.Idle,
		slot = 0,
		index = #Units.list + 1,
		riseUntil = 0,
		deadAt = 0,
		target = nil,
		targetPlayer = nil,
		hasTarget = false,
		tx = 0,
		tz = 0,
		inRange = false,
		attackTimer = 0,
		chargeUntil = 0,
		returning = false,
		regenTimer = 0,
		slowUntil = 0,
		burnUntil = 0,
		burnDps = 0,
		burnBy = nil,
		ax = x,
		az = z,
		bx = x,
		bz = z,
		part = nil,
	}
	Units.list[unit.index] = unit
	Units.byId[id] = unit
	if owner then
		table.insert(owner.units, unit)
		unit.slot = #owner.units
		syncArmyCount(owner)
	end
	return unit
end

-- Turns a freshly created Wall unit into a segment from (ax, az) to (bx, bz).
function Units.setWall(unit: Unit, ax: number, az: number, bx: number, bz: number, part: BasePart)
	unit.ax, unit.az, unit.bx, unit.bz = ax, az, bx, bz
	unit.x, unit.z = (ax + bx) / 2, (az + bz) / 2
	unit.part = part
	table.insert(Units.walls, unit)
end

-- Marks a unit dead. It stays in snapshots for Config.Army.DeathTime so
-- clients can show it falling, then Units.reapDead removes it.
function Units.kill(unit: Unit)
	if unit.deadAt > 0 then
		return
	end
	unit.deadAt = os.clock()
	unit.state = State.Dead
	unit.hp = 0
	unit.vx, unit.vz = 0, 0
	unit.target, unit.targetPlayer, unit.hasTarget = nil, nil, false
	unit.chargeUntil = 0
	unit.slowUntil, unit.burnUntil, unit.burnBy = 0, 0, nil
	if unit.kind == Kind.Wall then
		removeWall(unit)
	end
	detach(unit)
end

function Units.isAlive(unit: Unit): boolean
	return unit.deadAt == 0 and Units.byId[unit.id] == unit
end

-- Removes a unit immediately, with no death animation.
function Units.remove(unit: Unit)
	if Units.byId[unit.id] ~= unit then
		return
	end
	Units.byId[unit.id] = nil
	if unit.kind == Kind.Wall then
		removeWall(unit)
	end
	detach(unit)

	-- Swap-remove from the main list.
	local list = Units.list
	local last = list[#list]
	list[unit.index] = last
	last.index = unit.index
	list[#list] = nil
end

function Units.reapDead(now: number)
	local list = Units.list
	local deathTime = Config.Army.DeathTime
	for i = #list, 1, -1 do
		local unit = list[i]
		if unit.deadAt > 0 and now - unit.deadAt >= deathTime then
			Units.remove(unit)
		end
	end
end

-- Geometry ----------------------------------------------------------------------

local function closestOnSegment(ax: number, az: number, bx: number, bz: number, x: number, z: number): (number, number)
	local dx, dz = bx - ax, bz - az
	local len2 = dx * dx + dz * dz
	if len2 < 1e-6 then
		return ax, az
	end
	local t = math.clamp(((x - ax) * dx + (z - az) * dz) / len2, 0, 1)
	return ax + dx * t, az + dz * t
end

-- The point of a unit nearest (x, z): the segment for walls, the centre otherwise.
function Units.closestPoint(unit: Unit, x: number, z: number): (number, number)
	if unit.kind == Kind.Wall then
		return closestOnSegment(unit.ax, unit.az, unit.bx, unit.bz, x, z)
	end
	return unit.x, unit.z
end

local WALL_BLOCK = Config.Units.Wall.Thickness / 2 + 0.6 -- wall half-thickness + unit radius

-- Moves (x0, z0) -> (x1, z1) and returns where it ends up after walls push
-- it back out. Units slide along walls instead of passing through.
function Units.resolveWalls(x0: number, z0: number, x1: number, z1: number): (number, number)
	for _, wall in Units.walls do
		local cx, cz = closestOnSegment(wall.ax, wall.az, wall.bx, wall.bz, x1, z1)
		local dx, dz = x1 - cx, z1 - cz
		local d2 = dx * dx + dz * dz
		if d2 < WALL_BLOCK * WALL_BLOCK then
			local d = math.sqrt(d2)
			local nx, nz
			if d > 1e-4 then
				nx, nz = dx / d, dz / d
			else
				-- Exactly on the wall: push back towards the side we came from.
				local sx, sz = x0 - cx, z0 - cz
				local sd = math.sqrt(sx * sx + sz * sz)
				if sd < 1e-4 then
					sx, sz, sd = -(wall.bz - wall.az), wall.bx - wall.ax, 1
					sd = math.sqrt(sx * sx + sz * sz)
				end
				nx, nz = sx / sd, sz / sd
			end
			-- If we crossed over the wall's line this step, stay on the starting side.
			local px0, pz0 = closestOnSegment(wall.ax, wall.az, wall.bx, wall.bz, x0, z0)
			if (x0 - px0) * nx + (z0 - pz0) * nz < 0 then
				nx, nz = -nx, -nz
			end
			x1, z1 = cx + nx * WALL_BLOCK, cz + nz * WALL_BLOCK
		end
	end
	return x1, z1
end

-- Spatial hash ----------------------------------------------------------------
-- Holds living units only. Walls are added to every bucket along their length.

local BUCKET = Config.Sim.SpatialBucketSize
local buckets: { [number]: { Unit } } = {}
local usedBuckets: { { Unit } } = {}

local function bucketKey(bx: number, bz: number): number
	return (bx + 1024) * 2048 + (bz + 1024)
end

local function insert(key: number, unit: Unit)
	local b = buckets[key]
	if not b then
		b = {}
		buckets[key] = b
	end
	if #b == 0 then
		table.insert(usedBuckets, b)
	end
	b[#b + 1] = unit
end

-- Call once per tick before any queries.
function Units.rebuildHash()
	for _, b in usedBuckets do
		table.clear(b)
	end
	table.clear(usedBuckets)
	for _, unit in Units.list do
		if unit.deadAt > 0 then
			continue
		end
		if unit.kind == Kind.Wall then
			local dx, dz = unit.bx - unit.ax, unit.bz - unit.az
			local steps = math.max(1, math.ceil(math.sqrt(dx * dx + dz * dz) / (BUCKET / 2)))
			local lastKey = -1
			for i = 0, steps do
				local t = i / steps
				local key = bucketKey(math.floor((unit.ax + dx * t) / BUCKET), math.floor((unit.az + dz * t) / BUCKET))
				if key ~= lastKey then
					insert(key, unit)
					lastKey = key
				end
			end
		else
			insert(bucketKey(math.floor(unit.x / BUCKET), math.floor(unit.z / BUCKET)), unit)
		end
	end
end

-- Fills `out` with every unit in buckets touching the square around (x, z).
-- Callers do their own exact distance check. A wall may appear more than once.
function Units.query(x: number, z: number, radius: number, out: { Unit }): { Unit }
	table.clear(out)
	local n = 0
	for bx = math.floor((x - radius) / BUCKET), math.floor((x + radius) / BUCKET) do
		for bz = math.floor((z - radius) / BUCKET), math.floor((z + radius) / BUCKET) do
			local b = buckets[bucketKey(bx, bz)]
			if b then
				for _, unit in b do
					n += 1
					out[n] = unit
				end
			end
		end
	end
	return out
end

-- Terrain ----------------------------------------------------------------------
-- MapGen installs a walkability test (water and mountains are blocked).

local walkable: (x: number, z: number) -> boolean = function()
	return true
end

function Units.setWalkable(fn: (x: number, z: number) -> boolean)
	walkable = fn
end

function Units.isWalkable(x: number, z: number): boolean
	return walkable(x, z)
end

-- Moves (x0, z0) -> (x1, z1) unless that enters blocked terrain; slides along
-- one axis when it can.
function Units.blockTerrain(x0: number, z0: number, x1: number, z1: number): (number, number)
	if walkable(x1, z1) then
		return x1, z1
	end
	if walkable(x1, z0) then
		return x1, z0
	end
	if walkable(x0, z1) then
		return x0, z1
	end
	return x0, z0
end

-- Map bounds -------------------------------------------------------------------

local EDGE = Config.World.CellSize * Config.World.GridSize / 2 - 1

function Units.clampToMap(x: number, z: number): (number, number)
	return math.clamp(x, -EDGE, EDGE), math.clamp(z, -EDGE, EDGE)
end

return Units
