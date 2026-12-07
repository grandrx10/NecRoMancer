--!strict
-- Builds each player's snapshot (units within SnapshotRadius that are not
-- hidden in a forest) and sends it over an UnreliableRemoteEvent, split into
-- packets small enough to fit. Also forwards this tick's shots.
--
-- Forest hiding: army units standing in a forest are only sent to viewers
-- whose necromancer stands in that same forest (and always to their owner).
-- Hidden units are never sent, so this holds even against exploiters.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local Shots = require(ReplicatedStorage.Shared.Shots)
local Units = require(script.Parent.Units)
local ArmyService = require(script.Parent.ArmyService)

local SLOWED = Snapshot.Status.Slowed
local BURNING = Snapshot.Status.Burning

-- Snapshot status bits of a unit.
local function statusOf(unit: Units.Unit, now: number): number
	return (if now < unit.slowUntil then SLOWED else 0) + (if unit.burnUntil > 0 then BURNING else 0)
end

type Owner = Units.Owner
type Unit = Units.Unit

local SIM = Config.Sim
local RADIUS2 = SIM.SnapshotRadius * SIM.SnapshotRadius
local FAR2 = SIM.FarRadius * SIM.FarRadius
local MAX_PER_PACKET = SIM.PacketMaxUnits
local WALL = Snapshot.Kind.Wall

local VisibilityService = {}

local snapshotEvent: UnreliableRemoteEvent
local shotsEvent: UnreliableRemoteEvent
local visible: { Unit } = {}
local visibleShots: { Shots.Shot } = {}

-- Forest id at a world point (0 = not in a forest). MapGen installs the real one.
local forestAt: (x: number, z: number) -> number = function()
	return 0
end
-- Forest id of each unit this tick.
local unitForest: { [Unit]: number } = {}

VisibilityService.bytesSent = 0 -- to real players, reset by the stats reporter

function VisibilityService.setForestLookup(fn: (x: number, z: number) -> number)
	forestAt = fn
end

local function hiddenFrom(unit: Unit, viewer: Owner, viewerForest: number): boolean
	local f = unitForest[unit] or 0
	return f ~= 0 and f ~= viewerForest and unit.owner ~= viewer and unit.owner ~= nil
end

local function buildPackets(viewer: Owner, tick: number, serverTime: number, send: ((buffer) -> ())?)
	local now = os.clock()
	table.clear(visible)
	local n = 0
	local skipFar = tick % 2 == 1
	local vx, vz = viewer.x, viewer.z
	local viewerForest = forestAt(vx, vz)
	for _, unit in Units.list do
		if unit.kind == WALL then
			continue -- clients see the wall Part itself
		end
		local dx, dz = unit.x - vx, unit.z - vz
		local d2 = dx * dx + dz * dz
		if
			d2 <= RADIUS2
			and (d2 <= FAR2 or not skipFar or unit.owner == viewer)
			and not hiddenFrom(unit, viewer, viewerForest)
		then
			n += 1
			visible[n] = unit
		end
	end

	if n == 0 then
		-- An empty packet still keeps the client's clock fed.
		if send then
			send(Snapshot.create(0, serverTime))
		end
		return
	end

	local first = 1
	while first <= n do
		local count = math.min(MAX_PER_PACKET, n - first + 1)
		local b = Snapshot.create(count, serverTime)
		for j = 0, count - 1 do
			local unit = visible[first + j]
			Snapshot.write(b, j, unit.id, unit.kind, unit.owner == viewer, unit.state, unit.x, unit.z, unit.hp / unit.maxHp, statusOf(unit, now))
		end
		if send then
			send(b)
		end
		first += count
	end
end

local function sendShots(player: Player, viewer: Owner, shots: { Shots.Shot })
	if #shots == 0 then
		return
	end
	table.clear(visibleShots)
	local viewerForest = forestAt(viewer.x, viewer.z)
	for _, shot in shots do
		local dx, dz = shot.fromX - viewer.x, shot.fromZ - viewer.z
		if dx * dx + dz * dz <= RADIUS2 then
			local shooter = Units.byId[shot.shooterId]
			if not (shooter and hiddenFrom(shooter, viewer, viewerForest)) then
				table.insert(visibleShots, shot)
			end
		end
	end
	local first = 1
	while first <= #visibleShots do
		local count = math.min(Shots.MAX_PER_PACKET, #visibleShots - first + 1)
		local b = Shots.pack(visibleShots, first, count)
		VisibilityService.bytesSent += buffer.len(b)
		shotsEvent:FireClient(player, b)
		first += count
	end
end

function VisibilityService.send(tick: number, shots: { Shots.Shot })
	table.clear(unitForest)
	for _, unit in Units.list do
		if unit.owner then
			local f = forestAt(unit.x, unit.z)
			if f ~= 0 then
				unitForest[unit] = f
			end
		end
	end

	local serverTime = workspace:GetServerTimeNow()
	for _, player in Players:GetPlayers() do
		local owner = ArmyService.getOwner(player)
		-- Dead players keep receiving (from where they fell) so they see their army collapse.
		if owner then
			buildPackets(owner, tick, serverTime, function(b)
				VisibilityService.bytesSent += buffer.len(b)
				snapshotEvent:FireClient(player, b)
			end)
			sendShots(player, owner, shots)
		end
	end

	if Config.Debug.SimulateFakeSnapshots then
		for _, owner in ArmyService.getOwners() do
			if owner.player == nil and not owner.npc then
				buildPackets(owner, tick, serverTime, nil)
			end
		end
	end
end

function VisibilityService.start(snapshot: UnreliableRemoteEvent, shotEvent: UnreliableRemoteEvent)
	snapshotEvent = snapshot
	shotsEvent = shotEvent
end

return VisibilityService
