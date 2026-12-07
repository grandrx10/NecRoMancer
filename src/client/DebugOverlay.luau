--!strict
-- Performance overlay for the step 3 performance gate. Toggle with F3.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)

local DebugOverlay = {}

function DebugOverlay.start(getRenderStats: () -> { drawn: number, kbps: number }, getWalkStatus: () -> string)
	if not Config.Debug.ShowStats then
		return
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = "DebugOverlay"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 100

	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0, 0)
	label.Position = UDim2.fromOffset(8, 8)
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.BackgroundColor3 = Color3.new(0, 0, 0)
	label.BackgroundTransparency = 0.4
	label.TextColor3 = Color3.new(1, 1, 1)
	label.Font = Enum.Font.Code
	label.TextSize = 14
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = ""
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 6)
	padding.PaddingRight = UDim.new(0, 6)
	padding.PaddingTop = UDim.new(0, 4)
	padding.PaddingBottom = UDim.new(0, 4)
	padding.Parent = label
	label.Parent = gui
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.F3 then
			gui.Enabled = not gui.Enabled
		end
	end)

	local frames = 0
	local worst = 0
	local windowStart = os.clock()
	RunService.RenderStepped:Connect(function(dt)
		frames += 1
		worst = math.max(worst, dt)
		local now = os.clock()
		local window = now - windowStart
		if window < 0.5 then
			return
		end
		local render = getRenderStats()
		label.Text = string.format(
			"client  %d fps (worst frame %.1f ms)\n"
				.. "units   %d drawn, %.1f KB/s in\n"
				.. "server  %d Hz, tick %.2f ms, %d units, %.1f KB/s out per player\n"
				.. "walk    %s",
			math.round(frames / window),
			worst * 1000,
			render.drawn,
			render.kbps,
			ReplicatedStorage:GetAttribute("ServerFps") or 0,
			ReplicatedStorage:GetAttribute("ServerTickMs") or 0,
			ReplicatedStorage:GetAttribute("ServerUnits") or 0,
			ReplicatedStorage:GetAttribute("ServerKBpsPerPlayer") or 0,
			getWalkStatus()
		)
		frames, worst, windowStart = 0, 0, now
	end)
end

return DebugOverlay
