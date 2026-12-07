--!strict
-- Death screen: level reached, kills and points earned, with a respawn
-- countdown. Points do nothing until the next version.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Config = require(ReplicatedStorage.Shared.Config)

local player = Players.LocalPlayer

local DeathScreen = {}

local gui: ScreenGui
local panel: Frame
local statsLabel: TextLabel
local countdown: TextLabel
local shownAt = 0

local function text(parent: Instance, value: string, size: number, y: number, height: number): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Position = UDim2.fromOffset(0, y)
	l.Size = UDim2.new(1, 0, 0, height)
	l.Font = Enum.Font.GothamBold
	l.TextSize = size
	l.TextColor3 = Color3.new(1, 1, 1)
	l.Text = value
	l.Parent = parent
	return l
end

local function show(level: unknown, kills: unknown, points: unknown)
	statsLabel.Text = string.format(
		"Level reached  %s\nKills  %s\nPoints earned  %s",
		tostring(level),
		tostring(kills),
		tostring(points)
	)
	shownAt = os.clock()
	gui.Enabled = true
	panel.BackgroundTransparency = 1
	TweenService:Create(panel, TweenInfo.new(0.6), { BackgroundTransparency = 0.25 }):Play()
	task.spawn(function()
		local respawn = Config.Player.RespawnTime
		while gui.Enabled do
			local left = math.max(0, math.ceil(respawn - (os.clock() - shownAt)))
			countdown.Text = if left > 0 then string.format("Rising again in %d…", left) else "Rising again…"
			task.wait(0.2)
		end
	end)
end

function DeathScreen.start()
	gui = Instance.new("ScreenGui")
	gui.Name = "DeathScreen"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 30
	gui.IgnoreGuiInset = true
	gui.Enabled = false

	panel = Instance.new("Frame")
	panel.Size = UDim2.fromScale(1, 1)
	panel.BackgroundColor3 = Color3.fromRGB(15, 5, 20)
	panel.BorderSizePixel = 0
	panel.Parent = gui

	local box = Instance.new("Frame")
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	box.Position = UDim2.fromScale(0.5, 0.45)
	box.Size = UDim2.fromOffset(420, 260)
	box.BackgroundTransparency = 1
	box.Parent = panel

	local title = text(box, "Your army has fallen", 34, 0, 50)
	title.TextColor3 = Color3.fromRGB(200, 90, 255)
	statsLabel = text(box, "", 20, 70, 100)
	countdown = text(box, "", 16, 200, 24)
	countdown.TextColor3 = Color3.fromRGB(190, 190, 190)

	gui.Parent = player:WaitForChild("PlayerGui")

	local deathEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("DeathInfo") :: RemoteEvent
	deathEvent.OnClientEvent:Connect(show)
	player.CharacterAdded:Connect(function()
		gui.Enabled = false
	end)
end

return DeathScreen
