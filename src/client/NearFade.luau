--!strict
-- Fades scenery near your necromancer: any part with the "FadeNear"
-- attribute (houses, city keeps and walls, camp tents), so you and your army
-- stay visible behind them. Houses, keeps and tents have no collision; city
-- walls still block.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local FADE = 0.75 -- LocalTransparencyModifier when close
local RADIUS = 16 -- studs beyond the part's own half-size
local CHECK_EVERY = 0.1

local player = Players.LocalPlayer

local NearFade = {}

local parts: { [BasePart]: boolean } = {} -- part -> currently faded

local function track(inst: Instance)
	if inst:IsA("BasePart") and inst:GetAttribute("FadeNear") == true then
		parts[inst] = false
	end
end

local elapsed = 0
local function step(dt: number)
	elapsed += dt
	if elapsed < CHECK_EVERY then
		return
	end
	elapsed = 0
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local p = if root and root:IsA("BasePart") then root.Position else nil
	for part, faded in parts do
		if not part.Parent then
			parts[part] = nil
			continue
		end
		local near = false
		if p then
			local pos = part.Position
			local reach = RADIUS + math.max(part.Size.X, part.Size.Z) / 2
			near = (pos.X - p.X) ^ 2 + (pos.Z - p.Z) ^ 2 <= reach * reach
		end
		if near ~= faded then
			parts[part] = near
			part.LocalTransparencyModifier = if near then FADE else 0
		end
	end
end

function NearFade.start()
	for _, d in workspace:GetDescendants() do
		track(d)
	end
	workspace.DescendantAdded:Connect(function(d)
		-- Attributes are set before parenting on the server, so they're here.
		track(d)
	end)
	RunService.Heartbeat:Connect(step)
end

return NearFade
