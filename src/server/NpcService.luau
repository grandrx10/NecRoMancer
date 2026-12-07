--!strict
-- Villagers: spawning (per village and wild), wandering, and fleeing.
-- Villagers never fight back.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local Units = require(script.Parent.Units)
local ArmyService = require(script.Parent.ArmyService)

type Unit = Units.Unit

local V = Config.Villagers
local Kind = Snapshot.Kind
local State = Snapshot.State
local EDGE = Config.World.CellSize * Config.World.GridSize / 2 - 4
local SLOW = Config.Army.SlowFactor

-- `paused`: spawns nothing (a captured city). `maxAlive` / `radius` default to
-- the Config.Villagers village values.
export type Village = { x: number, z: number, alive: number, timer: number, paused: boolean, maxAlive: number, radius: number }

type Mode = "idle" | "walk" | "flee"

type Villager = {
	unit: Unit,
	village: Village?,
	homeX: number,
	homeZ: number,
	homeRadius: number,
	mode: Mode,
	timer: number,
	tx: number, -- walk target, or flee direction while fleeing
	tz: number,
}

local NpcService = {}

local villages: { Village } = {}
local villagers: { [Unit]: Villager } = {}
local villagerCount = 0
local wildTimer = 0

-- Returns whether a villager may spawn at this point. Map generation replaces
-- this with a grid check (grass or forest only).
local spawnFilter: (x: number, z: number) -> boolean = function()
	return true
end

function NpcService.setSpawnFilter(filter: (x: number, z: number) -> boolean)
	spawnFilter = filter
end

function NpcService.addVillage(x: number, z: number, maxAlive: number?, radius: number?): Village
	-- Start most of the way to the first batch so villages fill up quickly.
	local village: Village = {
		x = x,
		z = z,
		alive = 0,
		timer = V.VillageSpawnInterval * math.random() * 0.9,
		paused = false,
		maxAlive = maxAlive or V.VillageMaxAlive,
		radius = radius or V.VillageRadius,
	}
	table.insert(villages, village)
	return village
end

function NpcService.getVillagerCount(): number
	return villagerCount
end

local function randomRange(range: { number }): number
	return range[1] + math.random() * (range[2] - range[1])
end

local function startIdle(v: Villager)
	v.mode = "idle"
	v.timer = randomRange(V.IdleTime)
	v.unit.vx, v.unit.vz = 0, 0
end

local function spawnVillager(x: number, z: number, village: Village?)
	local unit = Units.create(Kind.Villager, nil, x, z, V.Health)
	if not unit then
		return
	end
	local v: Villager = {
		unit = unit,
		village = village,
		homeX = if village then village.x else x,
		homeZ = if village then village.z else z,
		homeRadius = if village then village.radius else V.WanderRadius,
		mode = "idle",
		timer = 0,
		tx = x,
		tz = z,
	}
	startIdle(v)
	villagers[unit] = v
	villagerCount += 1
	if village then
		village.alive += 1
	end
end

local function farFromNecromancers(x: number, z: number, minDist: number): boolean
	local min2 = minDist * minDist
	for _, owner in ArmyService.getOwners() do
		if owner.active then
			local dx, dz = owner.x - x, owner.z - z
			if dx * dx + dz * dz < min2 then
				return false
			end
		end
	end
	return true
end

local function trySpawnWild()
	for _ = 1, V.WildSpawnAttempts do
		local x = (math.random() * 2 - 1) * EDGE
		local z = (math.random() * 2 - 1) * EDGE
		if spawnFilter(x, z) and farFromNecromancers(x, z, V.WildMinPlayerDistance) then
			spawnVillager(x, z, nil)
			return
		end
	end
end

-- Called by CombatService when a villager takes damage.
function NpcService.onHit(unit: Unit, fromX: number, fromZ: number)
	local v = villagers[unit]
	if not v then
		return
	end
	local dx, dz = unit.x - fromX, unit.z - fromZ
	local d = math.sqrt(dx * dx + dz * dz)
	if d < 1e-3 then
		local a = math.random() * 2 * math.pi
		dx, dz, d = math.cos(a), math.sin(a), 1
	end
	v.mode = "flee"
	v.timer = V.FleeTime
	v.tx, v.tz = dx / d, dz / d
end

-- Called by CombatService when a villager dies.
function NpcService.onDeath(unit: Unit)
	local v = villagers[unit]
	if not v then
		return
	end
	villagers[unit] = nil
	villagerCount -= 1
	if v.village then
		v.village.alive -= 1
	end
end

function NpcService.step(dt: number)
	-- Spawning.
	for _, village in villages do
		if village.paused then
			continue
		end
		village.timer += dt
		if village.timer >= V.VillageSpawnInterval then
			village.timer = 0
			-- A batch of villagers walks out together.
			local batch = math.random(V.VillageBatchSize[1], V.VillageBatchSize[2])
			for _ = 1, batch do
				if village.alive >= village.maxAlive or villagerCount >= V.MapCap then
					break
				end
				local a = math.random() * 2 * math.pi
				local r = math.random() * village.radius * 0.5
				local x, z = village.x + math.cos(a) * r, village.z + math.sin(a) * r
				if Units.isWalkable(x, z) then
					spawnVillager(x, z, village)
				end
			end
		end
	end
	wildTimer += dt
	if wildTimer >= V.WildSpawnInterval then
		wildTimer = 0
		if villagerCount < V.MapCap then
			trySpawnWild()
		end
	end

	-- Behaviour.
	local now = os.clock()
	for unit, v in villagers do
		v.timer -= dt
		local vx, vz = 0, 0

		if v.mode == "idle" then
			if v.timer <= 0 then
				local a = math.random() * 2 * math.pi
				local r = math.random() * v.homeRadius
				v.tx, v.tz = v.homeX + math.cos(a) * r, v.homeZ + math.sin(a) * r
				v.mode = "walk"
			end
		elseif v.mode == "walk" then
			local dx, dz = v.tx - unit.x, v.tz - unit.z
			local d = math.sqrt(dx * dx + dz * dz)
			if d < 0.5 or v.timer < -15 then -- arrived, or stuck behind terrain
				startIdle(v)
			else
				local s = math.min(V.WalkSpeed, d / dt) / d
				vx, vz = dx * s, dz * s
			end
		else -- flee
			if v.timer <= 0 then
				startIdle(v)
			else
				vx, vz = v.tx * V.FleeSpeed, v.tz * V.FleeSpeed
			end
		end

		if now < unit.slowUntil then
			vx *= SLOW
			vz *= SLOW
		end
		unit.vx, unit.vz = vx, vz
		if vx ~= 0 or vz ~= 0 then
			local nx, nz = unit.x + vx * dt, unit.z + vz * dt
			if #Units.walls > 0 then
				nx, nz = Units.resolveWalls(unit.x, unit.z, nx, nz)
			end
			nx, nz = Units.blockTerrain(unit.x, unit.z, nx, nz)
			unit.x, unit.z = Units.clampToMap(nx, nz)
		end
		unit.state = if vx ~= 0 or vz ~= 0 then State.Move else State.Idle
	end
end

-- Spawns villagers at a village right away until it has `count` alive.
function NpcService.fill(village: Village, count: number)
	for _ = 1, count * 3 do
		if village.alive >= count then
			break
		end
		local a = math.random() * 2 * math.pi
		local r = math.random() * village.radius * 0.6
		local x, z = village.x + math.cos(a) * r, village.z + math.sin(a) * r
		if Units.isWalkable(x, z) then
			spawnVillager(x, z, village)
		end
	end
end

function NpcService.start(villagePoints: { { x: number, z: number } })
	for _, p in villagePoints do
		NpcService.addVillage(p.x, p.z)
	end
end

return NpcService
