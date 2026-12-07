--!strict
-- Detects the necromancer touching hostiles (against what this client sees)
-- and attacks the nearest one, once per BumpCooldown (no area damage). The
-- server validates and applies the damage.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local UnitRenderer = require(script.Parent.UnitRenderer)

local PLAYER = Config.Player
local DEAD = Snapshot.State.Dead
local PLAYER_R2 = PLAYER.BumpPlayerRadius * PLAYER.BumpPlayerRadius
-- Bump reach per unit kind: bigger units (towers, brutes) are bumped from further away.
local reach2: { [number]: number } = {}
local function reachOf(kind: number): number
	local r2 = reach2[kind]
	if not r2 then
		local r = PLAYER.BumpUnitRadius + UnitRenderer.radiusOf(kind) - UnitRenderer.radiusOf(Snapshot.Kind.Zombie)
		r2 = r * r
		reach2[kind] = r2
	end
	return r2
end

local TARGET_UNIT = 0
local TARGET_PLAYER = 1

local localPlayer = Players.LocalPlayer

local BumpController = {}

local bumpEvent: RemoteEvent
local readyAt = 0 -- os.clock() the next bump is allowed

local function getLiveRoot(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function step()
	local now = os.clock()
	if now < readyAt then
		return
	end
	local root = getLiveRoot(localPlayer)
	if not root then
		return
	end
	local p = root.Position
	local px, pz = p.X, p.Z

	-- Nearest hostile in reach (distance squared relative to its reach, so a
	-- big unit just at the edge of its reach counts as far).
	local bestType, bestId, bestScore = -1, 0, math.huge
	local function consider(targetType: number, id: number, d2: number, r2: number)
		if d2 <= r2 then
			local score = d2 / r2
			if score < bestScore then
				bestType, bestId, bestScore = targetType, id, score
			end
		end
	end

	for id, e in UnitRenderer.getEntries() do
		if e.friendly or e.state == DEAD or e.riseStart > 0 then
			continue
		end
		local dx, dz = e.x - px, e.z - pz
		consider(TARGET_UNIT, id, dx * dx + dz * dz, reachOf(e.kind))
	end

	-- Enemy walls: touching any point along the wall.
	local walls = workspace:FindFirstChild("Walls")
	if walls then
		for _, wall in walls:GetChildren() do
			if not wall:IsA("BasePart") or wall:GetAttribute("OwnerUserId") == localPlayer.UserId then
				continue
			end
			local id = wall:GetAttribute("UnitId")
			if typeof(id) ~= "number" then
				continue
			end
			local rel = wall.CFrame:PointToObjectSpace(p)
			local cx = math.clamp(rel.X, -wall.Size.X / 2, wall.Size.X / 2)
			local cz = math.clamp(rel.Z, -wall.Size.Z / 2, wall.Size.Z / 2)
			local dx, dz = rel.X - cx, rel.Z - cz
			consider(TARGET_UNIT, id, dx * dx + dz * dz, PLAYER.BumpUnitRadius * PLAYER.BumpUnitRadius)
		end
	end

	for _, other in Players:GetPlayers() do
		if other ~= localPlayer then
			local otherRoot = getLiveRoot(other)
			if otherRoot then
				local o = otherRoot.Position
				local dx, dz = o.X - px, o.Z - pz
				consider(TARGET_PLAYER, other.UserId, dx * dx + dz * dz, PLAYER_R2)
			end
		end
	end

	if bestType >= 0 then
		readyAt = now + PLAYER.BumpCooldown
		bumpEvent:FireServer(bestType, bestId)
	end
end

function BumpController.start()
	bumpEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Bump") :: RemoteEvent
	RunService.Heartbeat:Connect(step)
end

return BumpController
