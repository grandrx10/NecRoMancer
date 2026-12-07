--!strict
-- Necromancer armies: owners, summoning (including placed Towers and Walls),
-- commands, stat modifiers, and movement.
-- Targeting and attacks live in CombatService, which runs first each tick and
-- tells each unit whether it has a target and whether it is in range.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local Units = require(script.Parent.Units)
local ProgressionService = require(script.Parent.ProgressionService)
local Pathing = require(script.Parent.Pathing)

type Owner = Units.Owner
type Unit = Units.Unit

local ARMY = Config.Army
local WALL = Config.Units.Wall
local TOWER = Config.Units.Tower
local Kind = Snapshot.Kind
local State = Snapshot.State

-- Stats per unit kind, from Config.Units (by the same name).
local KIND_STATS: { [number]: any } = {}
for name, kind in Snapshot.KindByName do
	local stats = (Config.Units :: any)[name]
	if stats then
		KIND_STATS[kind] = stats
	end
end

local STATIONARY: { [number]: boolean } = {
	[Kind.Tower] = true,
	[Kind.Wall] = true,
}

local PLACE_SLACK = 8 -- extra studs allowed for lag when validating placement
local CELL = Config.World.CellSize

local ArmyService = {}

local owners: { Owner } = {}
local ownerByPlayer: { [Player]: Owner } = {}
local nextOwnerId = 0
local wallFolder: Folder

-- Blob slots: a golden-angle spiral gives an even, organic-looking blob.
local SLOT_X: { number } = {}
local SLOT_Z: { number } = {}
for i = 1, ARMY.MaxUnits do
	local r = ARMY.BlobInnerRadius + ARMY.BlobSpacing * math.sqrt(i)
	local a = i * 2.399963
	SLOT_X[i] = math.cos(a) * r
	SLOT_Z[i] = math.sin(a) * r
end

local function defaultMods(): Units.Mods
	return { damage = 1, health = 1, speed = 1, regen = 1, attackSpeed = 1 }
end

function ArmyService.createOwner(player: Player?, x: number, z: number): Owner
	nextOwnerId += 1
	local owner: Owner = {
		id = nextOwnerId,
		player = player,
		x = x,
		z = z,
		active = true,
		units = {},
		command = "follow",
		ax = x,
		az = z,
		mods = defaultMods(),
		npc = false,
	}
	table.insert(owners, owner)
	if player then
		ownerByPlayer[player] = owner
	end
	return owner
end

function ArmyService.clearArmy(owner: Owner)
	while #owner.units > 0 do
		Units.remove(owner.units[#owner.units])
	end
end

-- Every unit in the army dies (with the falling animation).
function ArmyService.collapseArmy(owner: Owner)
	while #owner.units > 0 do
		Units.kill(owner.units[#owner.units])
	end
end

function ArmyService.removeOwner(owner: Owner)
	ArmyService.clearArmy(owner)
	Pathing.forget(owner)
	local i = table.find(owners, owner)
	if i then
		table.remove(owners, i)
	end
	if owner.player then
		ownerByPlayer[owner.player] = nil
	end
end

function ArmyService.getOwner(player: Player): Owner?
	return ownerByPlayer[player]
end

function ArmyService.getOwners(): { Owner }
	return owners
end

function ArmyService.getStats(kind: number): any
	return KIND_STATS[kind]
end

function ArmyService.isStationary(kind: number): boolean
	return STATIONARY[kind] == true
end

-- The point an army gathers around and measures leash / aggro from.
function ArmyService.getCenter(owner: Owner): (number, number)
	if owner.command == "follow" then
		return owner.x, owner.z
	end
	return owner.ax, owner.az
end

local function createUnit(owner: Owner, kind: number, x: number, z: number): Unit?
	if #owner.units >= ARMY.MaxUnits then
		return nil
	end
	local stats = KIND_STATS[kind]
	if not stats then
		return nil
	end
	local unit = Units.create(kind, owner, x, z, stats.Health)
	if unit then
		unit.maxHp = unit.baseHp * owner.mods.health
		unit.hp = unit.maxHp
		unit.state = State.Rise
		unit.riseUntil = os.clock() + ARMY.SummonRiseTime
	end
	return unit
end

-- Creates a mobile unit beside the necromancer. Returns nil if the army is
-- full. Spirit cost is checked by the caller.
function ArmyService.summon(owner: Owner, kind: number): Unit?
	local angle = math.random() * 2 * math.pi
	local x, z = Units.clampToMap(owner.x + math.cos(angle) * 3, owner.z + math.sin(angle) * 3)
	return createUnit(owner, kind, x, z)
end

local function makeWallPart(unit: Unit, owner: Owner, ax: number, az: number, bx: number, bz: number): BasePart
	local length = math.sqrt((bx - ax) ^ 2 + (bz - az) ^ 2)
	local mid = Vector3.new((ax + bx) / 2, WALL.Height / 2, (az + bz) / 2)
	local look = CFrame.lookAt(mid, Vector3.new(bx, WALL.Height / 2, bz))

	local part = Instance.new("Part")
	part.Name = "Wall"
	part.Anchored = true
	part.CanCollide = true
	part.CanTouch = false
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Color = BrickColor.new("Sand green").Color
	part.Size = Vector3.new(WALL.Thickness, WALL.Height, length)
	part:SetAttribute("UnitId", unit.id)
	part:SetAttribute("OwnerUserId", if owner.player then owner.player.UserId else 0)
	part:SetAttribute("BaseColor", part.Color)

	-- Rise out of the ground like every other summon.
	part.CFrame = look - Vector3.new(0, WALL.Height, 0)
	part.Parent = wallFolder
	TweenService:Create(part, TweenInfo.new(ARMY.SummonRiseTime, Enum.EasingStyle.Quad), { CFrame = look }):Play()
	return part
end

-- Wall end within snap range of one of the owner's towers -> that tower.
local function snapToTower(owner: Owner, x: number, z: number): (number, number, boolean)
	local best2 = WALL.TowerSnapRadius * WALL.TowerSnapRadius
	local sx, sz, snapped = x, z, false
	for _, unit in owner.units do
		if unit.kind == Kind.Tower and unit.deadAt == 0 then
			local d2 = (unit.x - x) ^ 2 + (unit.z - z) ^ 2
			if d2 <= best2 then
				best2, sx, sz, snapped = d2, unit.x, unit.z, true
			end
		end
	end
	return sx, sz, snapped
end

local function withinPlaceRange(owner: Owner, x: number, z: number): boolean
	local max = Config.Placement.MaxDistance + PLACE_SLACK
	return (x - owner.x) ^ 2 + (z - owner.z) ^ 2 <= max * max and Units.isWalkable(x, z)
end

-- Places a tower at (x, z). Returns nil if out of range or the army is full.
function ArmyService.placeTower(owner: Owner, x: number, z: number): Unit?
	if not withinPlaceRange(owner, x, z) then
		return nil
	end
	x, z = Units.clampToMap(x, z)
	return createUnit(owner, Kind.Tower, x, z)
end

-- Works out a valid wall from the requested ends, or nil.
function ArmyService.planWall(owner: Owner, ax: number, az: number, bx: number, bz: number): (number?, number, number, number)
	if not (withinPlaceRange(owner, ax, az) and withinPlaceRange(owner, bx, bz)) then
		return nil, 0, 0, 0
	end
	local snapA, snapB
	ax, az, snapA = snapToTower(owner, ax, az)
	bx, bz, snapB = snapToTower(owner, bx, bz)
	local dx, dz = bx - ax, bz - az
	local length = math.sqrt(dx * dx + dz * dz)
	if length > WALL.MaxLength then
		if snapA and snapB then
			return nil, 0, 0, 0 -- the two towers are too far apart to join
		end
		bx, bz = ax + dx / length * WALL.MaxLength, az + dz / length * WALL.MaxLength
		length = WALL.MaxLength
	end
	if length < WALL.MinLength then
		return nil, 0, 0, 0
	end
	ax, az = Units.clampToMap(ax, az)
	bx, bz = Units.clampToMap(bx, bz)
	return ax, az, bx, bz
end

function ArmyService.placeWall(owner: Owner, ax: number, az: number, bx: number, bz: number): Unit?
	local pax, paz, pbx, pbz = ArmyService.planWall(owner, ax, az, bx, bz)
	if not pax then
		return nil
	end
	local unit = createUnit(owner, Kind.Wall, (pax + pbx) / 2, (paz + pbz) / 2)
	if unit then
		local part = makeWallPart(unit, owner, pax, paz, pbx, pbz)
		Units.setWall(unit, pax, paz, pbx, pbz, part)
	end
	return unit
end

-- Remotes -------------------------------------------------------------------

local function isFiniteNumber(v: unknown): boolean
	return typeof(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- unitName: a key of Config.Summons. Placed units also send the point(s).
local function onSummon(player: Player, unitName: unknown, x1: unknown, z1: unknown, x2: unknown, z2: unknown)
	if typeof(unitName) ~= "string" then
		return
	end
	local info = Config.Summons[unitName]
	local owner = ownerByPlayer[player]
	if not (info and owner and owner.active) or #owner.units >= ARMY.MaxUnits then
		return
	end
	if info.Unlock and not ProgressionService.isUnlocked(player, info.Unlock) then
		return
	end
	local kind = Snapshot.KindByName[unitName]
	local stats = KIND_STATS[kind]
	if not stats or ProgressionService.getSpirits(player) < stats.Cost then
		return
	end

	-- Placement is validated before any spirits are spent.
	if kind == Kind.Tower then
		if not (isFiniteNumber(x1) and isFiniteNumber(z1)) then
			return
		end
		local x, z = x1 :: number, z1 :: number
		if withinPlaceRange(owner, x, z) and ProgressionService.trySpend(player, stats.Cost) then
			ArmyService.placeTower(owner, x, z)
		end
	elseif kind == Kind.Wall then
		if not (isFiniteNumber(x1) and isFiniteNumber(z1) and isFiniteNumber(x2) and isFiniteNumber(z2)) then
			return
		end
		local ax, az, bx, bz = x1 :: number, z1 :: number, x2 :: number, z2 :: number
		if ArmyService.planWall(owner, ax, az, bx, bz) and ProgressionService.trySpend(player, stats.Cost) then
			ArmyService.placeWall(owner, ax, az, bx, bz)
		end
	elseif ProgressionService.trySpend(player, stats.Cost) then
		ArmyService.summon(owner, kind)
	end
end

-- command: "guard" | "cursor" (with x, z) or "recall".
local function onCommand(player: Player, command: unknown, x: unknown, z: unknown)
	local owner = ownerByPlayer[player]
	if not (owner and owner.active) then
		return
	end
	if command == "recall" then
		owner.command = "follow"
		for _, unit in owner.units do
			unit.target, unit.targetPlayer, unit.hasTarget = nil, nil, false
		end
		return
	end
	if (command ~= "guard" and command ~= "cursor") or not isFiniteNumber(x) or not isFiniteNumber(z) then
		return
	end
	-- Clamp the point to a sensible distance from the necromancer and to the map.
	local px, pz = x :: number, z :: number
	local dx, dz = px - owner.x, pz - owner.z
	local d = math.sqrt(dx * dx + dz * dz)
	if d > ARMY.MaxCommandDistance then
		px = owner.x + dx / d * ARMY.MaxCommandDistance
		pz = owner.z + dz / d * ARMY.MaxCommandDistance
	end
	px, pz = Units.clampToMap(px, pz)

	local changedSpot = owner.command == "follow"
		or (owner.ax - px) ^ 2 + (owner.az - pz) ^ 2 > ARMY.GuardRadius * ARMY.GuardRadius
	owner.command = command :: Units.Command
	owner.ax, owner.az = px, pz
	if changedSpot then
		-- New orders: drop old fights and head for the new spot.
		for _, unit in owner.units do
			if not STATIONARY[unit.kind] then
				unit.target, unit.targetPlayer, unit.hasTarget = nil, nil, false
				unit.returning = false
			end
		end
	end
end

-- Player hookup -----------------------------------------------------------

local function onCharacterAdded(owner: Owner, character: Model)
	local root = character:WaitForChild("HumanoidRootPart", 10) :: BasePart?
	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	if not (root and humanoid) then
		return
	end
	owner.x, owner.z = root.Position.X, root.Position.Z
	owner.command = "follow"
	owner.active = true

	humanoid.Died:Connect(function()
		owner.active = false
		owner.command = "follow"
		ArmyService.collapseArmy(owner)
	end)

	if Config.Debug.GiveTestArmy then
		for _ = 1, Config.Debug.TestUnitsPerPlayer do
			ArmyService.summon(owner, Kind.Zombie)
		end
	end
end

local function onPlayerAdded(player: Player)
	local owner = ArmyService.createOwner(player, 0, 0)
	owner.active = false
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(owner, character)
	end)
	if player.Character then
		task.spawn(onCharacterAdded, owner, player.Character)
	end
end

function ArmyService.start(summonEvent: RemoteEvent, commandEvent: RemoteEvent)
	wallFolder = Instance.new("Folder")
	wallFolder.Name = "Walls"
	wallFolder.Parent = workspace

	summonEvent.OnServerEvent:Connect(onSummon)
	commandEvent.OnServerEvent:Connect(onCommand)
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		local owner = ownerByPlayer[player]
		if owner then
			ArmyService.removeOwner(owner)
		end
	end)
end

-- Simulation ----------------------------------------------------------------

-- Reads real necromancers' positions and stat modifiers. Run first each tick.
function ArmyService.updateOwners()
	for _, owner in owners do
		local player = owner.player
		if not player then
			continue
		end
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if root then
			local p = root.Position
			owner.x, owner.z = p.X, p.Z
		end

		local mods = ProgressionService.getMods(player)
		if mods.health ~= owner.mods.health then
			-- Health points apply to units already alive, keeping their HP fraction.
			for _, unit in owner.units do
				local newMax = unit.baseHp * mods.health
				unit.hp = unit.hp * newMax / unit.maxHp
				unit.maxHp = newMax
			end
		end
		owner.mods = mods
	end
end

local neighbours: { Unit } = {}
local TOWER_BLOCK = TOWER.Radius + 0.8

-- Moves army units. Requires Units.rebuildHash() and CombatService.step()
-- to have run this tick.
function ArmyService.step(dt: number)
	local sepR = ARMY.SeparationRadius
	local sepStrength = ARMY.SeparationStrength
	local arrive = ARMY.ArriveRadius
	local now = os.clock()

	-- Pass 1: decide velocities from the current positions.
	for _, unit in Units.list do
		local owner = unit.owner
		if not owner or unit.slot == 0 or STATIONARY[unit.kind] then
			continue -- villager, dead, or a tower / wall
		end
		if now < unit.riseUntil or unit.chargeUntil > 0 then
			unit.vx, unit.vz = 0, 0
			continue -- rising from the ground, or a wizard charging
		end
		local stats = KIND_STATS[unit.kind]
		local speed = ARMY.MoveSpeed * owner.mods.speed * (if stats and stats.SpeedMult then stats.SpeedMult else 1)
		if now < unit.slowUntil then
			speed *= ARMY.SlowFactor
		end

		local vx, vz = 0, 0
		local gx, gz
		if unit.hasTarget then
			gx, gz = unit.tx, unit.tz
		else
			local cx, cz = ArmyService.getCenter(owner)
			gx, gz = cx + SLOT_X[unit.slot], cz + SLOT_Z[unit.slot]
		end
		if not unit.inRange then
			local dx, dz = gx - unit.x, gz - unit.z
			local dist = math.sqrt(dx * dx + dz * dz)
			if dist > arrive then
				local s = math.min(speed, dist / dt) / dist
				vx, vz = dx * s, dz * s
				-- Straight line blocked by water or mountains: follow the flow field.
				local ux, uz = dx / dist, dz / dist
				local probe = math.min(dist, CELL * 2)
				if
					not Units.isWalkable(unit.x + ux * probe, unit.z + uz * probe)
					or not Units.isWalkable(unit.x + ux * probe * 0.5, unit.z + uz * probe * 0.5)
				then
					local cx, cz = ArmyService.getCenter(owner)
					local field = Pathing.getField(owner, cx, cz, now)
					local fx, fz = Pathing.direction(field, unit.x, unit.z)
					if fx then
						vx, vz = fx * speed, fz * speed
					end
				end
			end
		end

		-- Separation steering keeps the blob from stacking; towers push harder.
		local px, pz = 0, 0
		for _, other in Units.query(unit.x, unit.z, TOWER_BLOCK, neighbours) do
			if other == unit or other.kind == Kind.Wall then
				continue
			end
			local r = if other.kind == Kind.Tower then TOWER_BLOCK else sepR
			local ox, oz = unit.x - other.x, unit.z - other.z
			local d2 = ox * ox + oz * oz
			if d2 < r * r then
				if d2 < 1e-4 then
					-- Exactly overlapping: push in a random direction.
					local a = math.random() * 2 * math.pi
					ox, oz, d2 = math.cos(a) * 0.01, math.sin(a) * 0.01, 1e-4
				end
				local d = math.sqrt(d2)
				local push = (r - d) / d
				if other.kind == Kind.Tower then
					push *= 3
				end
				px += ox * push
				pz += oz * push
			end
		end
		vx += px * sepStrength
		vz += pz * sepStrength

		local v = math.sqrt(vx * vx + vz * vz)
		if v > speed then
			vx, vz = vx / v * speed, vz / v * speed
		elseif v < 0.3 then
			vx, vz = 0, 0
		end
		unit.vx, unit.vz = vx, vz
	end

	-- Pass 2: move (walls block everyone), then set the visible state.
	for _, unit in Units.list do
		if not unit.owner or unit.slot == 0 then
			continue
		end
		if now < unit.riseUntil then
			unit.state = State.Rise
			continue
		end
		if not STATIONARY[unit.kind] and (unit.vx ~= 0 or unit.vz ~= 0) then
			local nx, nz = unit.x + unit.vx * dt, unit.z + unit.vz * dt
			if #Units.walls > 0 then
				nx, nz = Units.resolveWalls(unit.x, unit.z, nx, nz)
			end
			nx, nz = Units.blockTerrain(unit.x, unit.z, nx, nz)
			unit.x, unit.z = Units.clampToMap(nx, nz)
		end
		if unit.chargeUntil > 0 then
			unit.state = State.Charge
		elseif unit.hasTarget and unit.inRange then
			unit.state = State.Attack
		else
			unit.state = if unit.vx ~= 0 or unit.vz ~= 0 then State.Move else State.Idle
		end
	end
end

return ArmyService
