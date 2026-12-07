--!strict
-- Server entry point: builds the map, starts every service, and runs the
-- fixed-rate simulation tick.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)

Players.RespawnTime = Config.Player.RespawnTime

-- Remotes -------------------------------------------------------------------

local remotes = Instance.new("Folder")
remotes.Name = "Remotes"

local function remote(className: string, name: string): any
	local r = Instance.new(className)
	r.Name = name
	r.Parent = remotes
	return r
end

local snapshotEvent = remote("UnreliableRemoteEvent", "Snapshot") :: UnreliableRemoteEvent
local shotsEvent = remote("UnreliableRemoteEvent", "Shots") :: UnreliableRemoteEvent
local bumpEvent = remote("RemoteEvent", "Bump") :: RemoteEvent
local summonEvent = remote("RemoteEvent", "Summon") :: RemoteEvent
local commandEvent = remote("RemoteEvent", "Command") :: RemoteEvent
local spendStatEvent = remote("RemoteEvent", "SpendStat") :: RemoteEvent
local unlockEvent = remote("RemoteEvent", "Unlock") :: RemoteEvent
local deathEvent = remote("RemoteEvent", "DeathInfo") :: RemoteEvent
local knockbackEvent = remote("RemoteEvent", "Knockback") :: RemoteEvent
local getMap = remote("RemoteFunction", "GetMap") :: RemoteFunction

-- Map -------------------------------------------------------------------------

local MapGen = require(script.MapGen)
local Units = require(script.Units)
local Pathing = require(script.Pathing)

local map = MapGen.generate(Config.Debug.Seed)
MapGen.build(map)
Units.setWalkable(function(x, z)
	return MapGen.isWalkable(map, x, z)
end)
Pathing.setCells(map.cells)
getMap.OnServerInvoke = function()
	return map.cells
end

-- The old flat-world spawn point is not used; characters are placed below.
local oldSpawn = workspace:FindFirstChild("SpawnLocation")
if oldSpawn then
	oldSpawn:Destroy()
end

remotes.Parent = ReplicatedStorage

-- Services ------------------------------------------------------------------

local ProgressionService = require(script.ProgressionService)
local ArmyService = require(script.ArmyService)
local NpcService = require(script.NpcService)
local CombatService = require(script.CombatService)
local VisibilityService = require(script.VisibilityService)
local TestArmies = require(script.TestArmies)
local SoldierService = require(script.SoldierService)
local CityService = require(script.CityService)

local Grid = require(ReplicatedStorage.Shared.Grid)

ProgressionService.start(spendStatEvent, unlockEvent, deathEvent)
ArmyService.start(summonEvent, commandEvent)
NpcService.setSpawnFilter(function(x, z)
	local cell = Grid.getAt(map.cells, x, z)
	return cell == Grid.Cell.Grass or cell == Grid.Cell.Forest
end)
NpcService.start(map.villages)
SoldierService.setCampFilter(function(x, z)
	return Grid.getAt(map.cells, x, z) == Grid.Cell.Grass
end)
SoldierService.setVillages(map.villages)
SoldierService.start()
CityService.start(map.cities)
CombatService.start(bumpEvent, knockbackEvent)
VisibilityService.setForestLookup(function(x, z)
	return MapGen.forestAt(map, x, z)
end)
VisibilityService.start(snapshotEvent, shotsEvent)
TestArmies.start()

-- Characters ----------------------------------------------------------------
-- Characters keep the player's own avatar; only gameplay stats are set here.

local function setupCharacter(player: Player, character: Model)
	local humanoid = character:WaitForChild("Humanoid") :: Humanoid
	local root = character:WaitForChild("HumanoidRootPart") :: BasePart
	humanoid.MaxHealth = Config.Player.MaxHealth
	humanoid.Health = Config.Player.MaxHealth
	humanoid.WalkSpeed = Config.Player.WalkSpeed
	humanoid.UseJumpPower = true
	humanoid.JumpPower = 0
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	-- Roblox's default Health script regenerates 1% of MaxHealth per second,
	-- which matches Config.Player.RegenPerSecond at 100 HP.

	-- Respawn on open land away from other necromancers.
	local avoid = {}
	for _, other in Players:GetPlayers() do
		local otherRoot = other ~= player and other.Character and other.Character:FindFirstChild("HumanoidRootPart")
		if otherRoot and otherRoot:IsA("BasePart") then
			table.insert(avoid, otherRoot.Position)
		end
	end
	for _, owner in ArmyService.getOwners() do
		if owner.player == nil then
			table.insert(avoid, Vector3.new(owner.x, 0, owner.z))
		end
	end
	local spawnPoint = MapGen.findSpawn(map, avoid, Config.Player.SpawnMinDistance)
	task.defer(function()
		character:PivotTo(CFrame.new(spawnPoint + Vector3.new(0, root.Size.Y + 2, 0)))
	end)

	CombatService.protect(player, character, Config.Player.SpawnProtection)
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character)
		setupCharacter(player, character)
	end)
	if player.Character then
		task.spawn(setupCharacter, player, player.Character)
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

-- Fixed-rate simulation tick --------------------------------------------------

local TICK = 1 / Config.Sim.TickRate
local accumulator = 0
local tick = 0

-- Stats, published as ReplicatedStorage attributes for the client overlay.
local statFrames = 0
local statTickTime = 0
local statTicks = 0
local statClock = os.clock()

RunService.Heartbeat:Connect(function(dt)
	statFrames += 1
	accumulator += dt
	if accumulator >= TICK then
		accumulator -= TICK
		if accumulator > TICK then
			accumulator = 0 -- fell far behind: drop ticks instead of spiralling
		end
		tick += 1

		local t0 = os.clock()
		TestArmies.step(TICK)
		SoldierService.step(TICK)
		CityService.step(TICK)
		ArmyService.updateOwners()
		NpcService.step(TICK)
		Units.reapDead(os.clock())
		Units.rebuildHash()
		CombatService.step(TICK, tick)
		ArmyService.step(TICK)
		VisibilityService.send(tick, CombatService.shots)
		statTickTime += os.clock() - t0
		statTicks += 1
	end

	local now = os.clock()
	local elapsed = now - statClock
	if elapsed >= 1 then
		local playerCount = math.max(#Players:GetPlayers(), 1)
		ReplicatedStorage:SetAttribute("ServerFps", math.round(statFrames / elapsed))
		ReplicatedStorage:SetAttribute("ServerTickMs", if statTicks > 0 then statTickTime / statTicks * 1000 else 0)
		ReplicatedStorage:SetAttribute("ServerUnits", #Units.list)
		ReplicatedStorage:SetAttribute("ServerKBpsPerPlayer", VisibilityService.bytesSent / elapsed / 1024 / playerCount)
		statFrames, statTickTime, statTicks = 0, 0, 0
		VisibilityService.bytesSent = 0
		statClock = now
	end
end)
