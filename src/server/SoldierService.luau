--!strict
-- Soldiers. Each group is an NPC "army" (an Owner with no player) of Soldier
-- units, so it reuses the army follow / fight code. Soldiers leave villagers
-- alone.
--
--   Roaming groups  spawn out of every player's view, wander the map, and
--                   chase any necromancer they spot.
--   Garrisons       hold a home point (a camp or a city): they chase
--                   necromancers who come within their guard radius, then
--                   return home.
--   Camps           tents with a garrison that pop up out of view. When the
--                   garrison is wiped out the camp burns down; a new one
--                   appears somewhere else later.
--   Village guards  now and then a village sends out a batch of swordsmen
--                   who guard it.
--
-- Group movement follows a flow field (Pathing) when its straight path is
-- blocked, so garrisons find the gates of walled cities.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local Units = require(script.Parent.Units)
local ArmyService = require(script.Parent.ArmyService)
local Pathing = require(script.Parent.Pathing)

local S = Config.Soldiers
local CAMP = Config.Camps
local GUARDS = Config.VillageGuards
local CELL = Config.World.CellSize
local EDGE = Config.World.CellSize * Config.World.GridSize / 2 - 20

type Home = { x: number, z: number, radius: number }

export type Group = {
	owner: Units.Owner,
	wx: number, -- roam waypoint
	wz: number,
	chasing: Player?,
	home: Home?, -- garrisons hold this point
}

type Camp = { group: Group, model: Model, burning: boolean }

local SoldierService = {}

local groups: { Group } = {}
local camps: { Camp } = {}
local villagePoints: { { x: number, z: number } } = {}
local villageGuards: { [number]: Group } = {} -- village index -> its guard batch
local guardTimer = 0
local spawnTimer = 0
local campTimer = CAMP.SpawnInterval * 0.75 -- first camps appear soon after start
local campFolder: Folder

-- Where a camp may stand (MapGen installs a grass-only check).
local campFilter: (x: number, z: number) -> boolean = function(x, z)
	return Units.isWalkable(x, z)
end

function SoldierService.setCampFilter(fn: (x: number, z: number) -> boolean)
	campFilter = fn
end

local function playerPositions(): { Vector3 }
	local list = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			table.insert(list, root.Position)
		end
	end
	return list
end

local function farFromAll(x: number, z: number, positions: { Vector3 }, minDist: number): boolean
	for _, p in positions do
		if (p.X - x) ^ 2 + (p.Z - z) ^ 2 < minDist * minDist then
			return false
		end
	end
	return true
end

local function randomWalkable(): (number?, number)
	for _ = 1, 40 do
		local x, z = (math.random() * 2 - 1) * EDGE, (math.random() * 2 - 1) * EDGE
		if Units.isWalkable(x, z) then
			return x, z
		end
	end
	return nil, 0
end

-- Unit counts by unit name, e.g. { Soldier = 12, HumanKnight = 4 }.
export type Composition = { [string]: number }

local SPAWN_ORDER = { "HumanRider", "HumanKnight", "Soldier" } -- riders lead

local function makeGroup(x: number, z: number, composition: Composition, home: Home?): Group
	local owner = ArmyService.createOwner(nil, x, z)
	owner.npc = true
	for _, name in SPAWN_ORDER do
		for _ = 1, composition[name] or 0 do
			local unit = ArmyService.summon(owner, Snapshot.KindByName[name])
			if unit then
				unit.riseUntil = 0 -- soldiers march in; they don't rise from the ground
			end
		end
	end
	local group: Group = { owner = owner, wx = x, wz = z, chasing = nil, home = home }
	table.insert(groups, group)
	return group
end

-- A garrison holding (x, z), chasing necromancers within `radius` of it.
function SoldierService.spawnGarrison(x: number, z: number, composition: Composition, radius: number): Group
	return makeGroup(x, z, composition, { x = x, z = z, radius = radius })
end

-- Villages (not cities) that may send out guard batches.
function SoldierService.setVillages(points: { { x: number, z: number } })
	villagePoints = points
end

function SoldierService.aliveCount(group: Group): number
	return #group.owner.units
end

local function trySpawnRoaming()
	local positions = playerPositions()
	for _ = 1, 20 do
		local x, z = randomWalkable()
		if x and farFromAll(x, z, positions, S.SpawnMinPlayerDistance) then
			local group = makeGroup(x, z, { Soldier = math.random(S.GroupSize[1], S.GroupSize[2]) }, nil)
			local wx, wz = randomWalkable()
			group.wx, group.wz = wx or x, wz
			return
		end
	end
end

-- Camps ---------------------------------------------------------------------------

local CANVAS = { BrickColor.new("Brick yellow").Color, BrickColor.new("Light stone grey").Color, BrickColor.new("Bright red").Color }

local function campPart(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Material = Enum.Material.SmoothPlastic
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p:SetAttribute("FadeNear", true)
	p.Parent = model
	return p
end

local function buildCamp(x: number, z: number): Model
	local model = Instance.new("Model")
	model.Name = "SoldierCamp"
	local tents = math.random(3, 5)
	for i = 1, tents do
		local a = (i / tents) * 2 * math.pi + math.random() * 0.4
		local tx, tz = x + math.cos(a) * 11, z + math.sin(a) * 11
		-- A square block turned 45 degrees and half sunk: a triangular tent.
		local face = CFrame.lookAt(Vector3.new(tx, 0, tz), Vector3.new(x, 0, z))
		campPart(model, "Tent", Vector3.new(5.5, 5.5, 7), face * CFrame.Angles(0, 0, math.pi / 4), CANVAS[math.random(1, #CANVAS)])
		campPart(model, "TentDoor", Vector3.new(1.6, 2.2, 0.2), face * CFrame.new(0, 1.1, -3.55), Color3.fromRGB(40, 30, 25))
	end
	-- Campfire.
	for i = 0, 2 do
		campPart(model, "Log", Vector3.new(0.5, 0.5, 3), CFrame.new(x, 0.25, z) * CFrame.Angles(0, i * math.pi / 3, 0), BrickColor.new("Reddish brown").Color)
	end
	local ember = campPart(model, "Ember", Vector3.new(1, 0.4, 1), CFrame.new(x, 0.4, z), Color3.fromRGB(255, 120, 40))
	ember.Material = Enum.Material.Neon
	local fire = Instance.new("Fire")
	fire.Size = 3
	fire.Heat = 6
	fire.Parent = ember
	-- Banner.
	campPart(model, "BannerPole", Vector3.new(0.4, 9, 0.4), CFrame.new(x + 5, 4.5, z + 5), BrickColor.new("Brown").Color)
	campPart(model, "Banner", Vector3.new(0.15, 2.5, 3.5), CFrame.new(x + 5, 7.5, z + 6.8), Color3.fromRGB(170, 30, 30))
	model.Parent = campFolder

	-- Rise up out of the ground.
	for _, d in model:GetChildren() do
		if d:IsA("BasePart") then
			local final = d.CFrame
			d.CFrame = final - Vector3.new(0, 10, 0)
			TweenService:Create(d, TweenInfo.new(1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = final }):Play()
		end
	end
	return model
end

local function burnCamp(camp: Camp)
	camp.burning = true
	for _, d in camp.model:GetChildren() do
		if d:IsA("BasePart") then
			if d.Name == "Tent" or d.Name == "Banner" then
				local fire = Instance.new("Fire")
				fire.Size = 7
				fire.Heat = 12
				fire.Parent = d
				local smoke = Instance.new("Smoke")
				smoke.RiseVelocity = 6
				smoke.Opacity = 0.25
				smoke.Parent = d
			end
			TweenService:Create(d, TweenInfo.new(CAMP.BurnTime * 0.7), { Color = Color3.fromRGB(25, 20, 18) }):Play()
		end
	end
	task.delay(CAMP.BurnTime, function()
		for _, d in camp.model:GetChildren() do
			if d:IsA("BasePart") then
				TweenService:Create(d, TweenInfo.new(1.5), { Transparency = 1, CFrame = d.CFrame - Vector3.new(0, 3, 0) }):Play()
			end
		end
		task.delay(1.6, function()
			camp.model:Destroy()
		end)
	end)
end

local function campSpotOk(x: number, z: number): boolean
	for dz = -16, 16, 8 do
		for dx = -16, 16, 8 do
			if not campFilter(x + dx, z + dz) then
				return false
			end
		end
	end
	for _, c in camps do
		local home = c.group.home :: Home
		if (home.x - x) ^ 2 + (home.z - z) ^ 2 < 200 * 200 then
			return false
		end
	end
	return true
end

local function trySpawnCamp()
	local positions = playerPositions()
	for _ = 1, 30 do
		local x, z = randomWalkable()
		if x and farFromAll(x, z, positions, S.SpawnMinPlayerDistance) and campSpotOk(x, z) then
			local model = buildCamp(x, z)
			local group = SoldierService.spawnGarrison(x, z, { Soldier = math.random(CAMP.GarrisonSize[1], CAMP.GarrisonSize[2]) }, CAMP.GuardRadius)
			table.insert(camps, { group = group, model = model, burning = false })
			return
		end
	end
end

-- Behaviour ------------------------------------------------------------------------

local function liveRoot(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return root
	end
	return nil
end

-- Nearest live necromancer within `radius` of (x, z) (and, for garrisons,
-- within their guard radius of home).
local function nearestPlayer(x: number, z: number, radius: number, home: Home?): (Player?, Vector3?)
	local best, bestPos, bestD2 = nil, nil, radius * radius
	for _, player in Players:GetPlayers() do
		local root = liveRoot(player)
		if root then
			local p = root.Position
			local d2 = (p.X - x) ^ 2 + (p.Z - z) ^ 2
			local inZone = home == nil or (p.X - home.x) ^ 2 + (p.Z - home.z) ^ 2 <= home.radius * home.radius
			if d2 < bestD2 and inZone then
				best, bestPos, bestD2 = player, p, d2
			end
		end
	end
	return best, bestPos
end

-- Moves the group's centre toward (tx, tz). Goes straight when it can,
-- otherwise follows a flow field around walls, rivers and mountains.
-- Returns whether it moved.
local function moveOwner(g: Group, tx: number, tz: number, speed: number, dt: number): boolean
	local owner = g.owner
	local dx, dz = tx - owner.x, tz - owner.z
	local dist = math.sqrt(dx * dx + dz * dz)
	if dist < 2 then
		return false
	end
	local ux, uz = dx / dist, dz / dist
	local probe = math.min(dist, CELL * 2)
	if
		not Units.isWalkable(owner.x + ux * probe, owner.z + uz * probe)
		or not Units.isWalkable(owner.x + ux * probe * 0.5, owner.z + uz * probe * 0.5)
	then
		local field = Pathing.getField(g, tx, tz, os.clock())
		local fx, fz = Pathing.direction(field, owner.x, owner.z)
		if fx then
			ux, uz = fx, fz
		end
	end
	local step = math.min(speed * dt, dist)
	local nx, nz = Units.blockTerrain(owner.x, owner.z, owner.x + ux * step, owner.z + uz * step)
	local moved = nx ~= owner.x or nz ~= owner.z
	owner.x, owner.z = nx, nz
	return moved
end

local function stepGroup(g: Group, dt: number)
	local owner = g.owner
	local home = g.home

	-- Keep chasing while the target is alive and close (and, for garrisons,
	-- still inside the guarded area).
	local chasePos: Vector3? = nil
	if g.chasing then
		local root = liveRoot(g.chasing :: Player)
		local p = root and root.Position
		if
			p
			and (p.X - owner.x) ^ 2 + (p.Z - owner.z) ^ 2 <= S.GiveUpRadius ^ 2
			and (home == nil or (p.X - home.x) ^ 2 + (p.Z - home.z) ^ 2 <= (home.radius * 1.2) ^ 2)
		then
			chasePos = p
		else
			g.chasing = nil
		end
	end
	if not g.chasing then
		local found, pos = nearestPlayer(owner.x, owner.z, S.DetectRadius, home)
		if found then
			g.chasing, chasePos = found, pos
		end
	end

	if chasePos then
		moveOwner(g, chasePos.X, chasePos.Z, S.ChaseSpeed, dt)
	elseif home then
		moveOwner(g, home.x, home.z, S.RoamSpeed, dt)
	elseif not moveOwner(g, g.wx, g.wz, S.RoamSpeed, dt) then
		-- Reached the waypoint, or stuck against terrain: pick another.
		local wx, wz = randomWalkable()
		if wx then
			g.wx, g.wz = wx, wz
		end
	end
end

local function roamingCount(): number
	local n = 0
	for _, g in groups do
		if not g.home then
			n += 1
		end
	end
	return n
end

local function activeCamps(): number
	local n = 0
	for _, c in camps do
		if not c.burning then
			n += 1
		end
	end
	return n
end

-- Now and then a random unguarded village sends out a batch of swordsmen.
local function tryVillageGuards()
	local alive = 0
	for i, g in villageGuards do
		if #g.owner.units == 0 then
			villageGuards[i] = nil
		else
			alive += 1
		end
	end
	if alive >= GUARDS.MaxGroups or #villagePoints == 0 or math.random() > GUARDS.Chance then
		return
	end
	local i = math.random(1, #villagePoints)
	if villageGuards[i] then
		return
	end
	local v = villagePoints[i]
	villageGuards[i] = SoldierService.spawnGarrison(v.x, v.z, { Soldier = math.random(GUARDS.Size[1], GUARDS.Size[2]) }, GUARDS.GuardRadius)
end

function SoldierService.step(dt: number)
	guardTimer += dt
	if guardTimer >= GUARDS.Interval then
		guardTimer = 0
		tryVillageGuards()
	end
	spawnTimer += dt
	if spawnTimer >= S.SpawnInterval then
		spawnTimer = 0
		if roamingCount() < S.MaxGroups then
			trySpawnRoaming()
		end
	end
	campTimer += dt
	if campTimer >= CAMP.SpawnInterval then
		campTimer = 0
		if activeCamps() < CAMP.MaxCamps then
			trySpawnCamp()
		end
	end

	-- Camps whose garrison is gone burn down.
	for i = #camps, 1, -1 do
		local camp = camps[i]
		if not camp.burning and #camp.group.owner.units == 0 then
			burnCamp(camp)
			table.remove(camps, i)
		end
	end

	for i = #groups, 1, -1 do
		local g = groups[i]
		if #g.owner.units == 0 then
			ArmyService.removeOwner(g.owner) -- wiped out
			Pathing.forget(g)
			table.remove(groups, i)
		else
			stepGroup(g, dt)
		end
	end
end

function SoldierService.start()
	campFolder = Instance.new("Folder")
	campFolder.Name = "Camps"
	campFolder.Parent = workspace
end

return SoldierService
