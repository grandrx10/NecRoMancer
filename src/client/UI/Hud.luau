--!strict
-- The HUD:
--   bottom left    HP bar, level and XP bar
--   top            spirits and army count
--   bottom centre  summon bar: Zombie, then each unit in the order you
--                  unlocked it (hotkeys 1-9 then 0 follow the bar), and the
--                  Recall button (R). Shrinks to fit narrow screens.
--   right          army stats panel: points spent in each, + buttons
--   T / button     unlock tree (UnlockTree)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local PlacementController = require(script.Parent.Parent.PlacementController)
local InputController = require(script.Parent.Parent.InputController)
local UnitPreview = require(script.Parent.UnitPreview)
local UnlockTree = require(script.Parent.UnlockTree)

local player = Players.LocalPlayer
local MAX_UNITS = Config.Army.MaxUnits
local PROG = Config.Progression
local TREE = Config.SkillTree

local PURPLE = Color3.fromRGB(150, 110, 255)
local PANEL = Color3.fromRGB(25, 20, 35)
local READY = Color3.fromRGB(55, 40, 80)
local DISABLED = Color3.fromRGB(40, 40, 40)
local FAIL = Color3.fromRGB(170, 30, 30)
local WHITE = Color3.new(1, 1, 1)

local STAT_LABELS = {
	Damage = "Damage",
	Health = "Health",
	MoveSpeed = "Move speed",
	Regeneration = "Regeneration",
	AttackSpeed = "Attack speed",
}

local NUMBER_KEYS = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
	[Enum.KeyCode.Five] = 5,
	[Enum.KeyCode.Six] = 6,
	[Enum.KeyCode.Seven] = 7,
	[Enum.KeyCode.Eight] = 8,
	[Enum.KeyCode.Nine] = 9,
	[Enum.KeyCode.Zero] = 10,
}

local SLOT_W, SLOT_H, SLOT_GAP = 100, 118, 8

type SlotButton = { unit: string, frame: TextButton, key: TextLabel, cost: TextLabel, stroke: UIStroke }

local Hud = {}

local summonEvent: RemoteEvent
local spendStatEvent: RemoteEvent

local gui: ScreenGui
local countLabel: TextLabel
local hpFill: Frame
local hpLabel: TextLabel
local levelLabel: TextLabel
local xpFill: Frame
local bar: Frame
local recallButton: TextButton
local hintLabel: TextLabel -- "raise some zombies" tip while your army is empty
local slotOrder: { string } = {} -- unit names on the bar, left to right
local slotButtons: { [string]: SlotButton } = {}
local statsTitle: TextLabel
local statRows: { [string]: { value: TextLabel, plus: TextButton } } = {}
local treeButton: TextButton
local pulseTargets: { GuiObject } = {}

-- Helpers ------------------------------------------------------------------------

local function num(name: string): number
	local v = player:GetAttribute(name)
	return if typeof(v) == "number" then v else 0
end

local function unlocked(node: string?): boolean
	return node == nil or player:GetAttribute("Unlocked_" .. node) == true
end

local function corner(parent: Instance, radius: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 8)
	c.Parent = parent
end

local function label(parent: Instance, text: string, size: number, props: { [string]: any }?): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = Enum.Font.GothamBold
	l.TextSize = size
	l.TextColor3 = WHITE
	l.Text = text
	l.Size = UDim2.fromScale(1, 1)
	if props then
		local target: any = l
		for k, v in props do
			target[k] = v
		end
	end
	l.Parent = parent
	return l
end

local function frame(parent: Instance, props: { [string]: any }): Frame
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	local target: any = f
	for k, v in props do
		target[k] = v
	end
	f.Parent = parent
	return f
end

local function unitCost(unit: string): number
	return (Config.Units :: any)[unit].Cost
end

-- Whether this unit can be summoned right now (client-side guess; the server
-- checks again).
local function canSummon(unit: string): boolean
	local info = Config.Summons[unit]
	if not info or not unlocked(info.Unlock) then
		return false
	end
	return num("Spirits") >= unitCost(unit) and num("ArmyCount") < MAX_UNITS
end

local function flashFail(unit: string)
	local b = slotButtons[unit]
	if not b then
		return
	end
	b.frame.BackgroundColor3 = FAIL
	TweenService:Create(b.frame, TweenInfo.new(0.35), { BackgroundColor3 = if canSummon(unit) then READY else DISABLED }):Play()
end

local function trySummon(unit: string)
	local info = Config.Summons[unit]
	if not info then
		return
	end
	if not canSummon(unit) then
		flashFail(unit)
		return
	end
	if info.Placed then
		PlacementController.begin(unit)
	else
		summonEvent:FireServer(unit)
	end
end

-- Summon bar -----------------------------------------------------------------------

local function makeSlot(unit: string): SlotButton
	local info = Config.Summons[unit]
	local button = Instance.new("TextButton")
	button.Name = unit
	button.Text = ""
	button.AutoButtonColor = false
	button.Size = UDim2.fromOffset(SLOT_W, SLOT_H)
	button.BackgroundColor3 = DISABLED
	corner(button)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = Color3.fromRGB(90, 70, 130)
	stroke.Parent = button
	button.Parent = bar

	local preview = UnitPreview.create(unit, button, false)
	preview.Position = UDim2.fromOffset(4, 4)
	preview.Size = UDim2.new(1, -8, 0, 66)

	local key = label(button, "", 14, {
		Position = UDim2.fromOffset(7, 4),
		Size = UDim2.fromOffset(20, 18),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(220, 220, 220),
		TextStrokeTransparency = 0.4,
		ZIndex = 2,
	})
	local title = label(button, info.Title, 12, { Position = UDim2.fromOffset(3, 72), Size = UDim2.new(1, -6, 0, 18), TextScaled = true, ZIndex = 2 })
	local fit = Instance.new("UITextSizeConstraint")
	fit.MaxTextSize = 12
	fit.Parent = title
	local cost = label(button, "", 12, {
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 0, 18),
		Font = Enum.Font.Gotham,
		TextColor3 = Color3.fromRGB(190, 160, 255),
		ZIndex = 2,
	})
	local c = unitCost(unit)
	cost.Text = string.format("%d spirit%s", c, if c == 1 then "" else "s")

	if info.Placed then
		-- Press to start placing, so you can drag straight onto the map.
		button.MouseButton1Down:Connect(function()
			trySummon(unit)
		end)
	else
		button.Activated:Connect(function()
			trySummon(unit)
		end)
	end
	return { unit = unit, frame = button, key = key, cost = cost, stroke = stroke }
end

local barScale: UIScale

-- Shrinks the bar when it is wider than the screen.
local function fitBar()
	local camera = workspace.CurrentCamera
	local width = bar.Size.X.Offset
	if camera and width > 0 then
		barScale.Scale = math.min(1, (camera.ViewportSize.X - 40) / width)
	end
end

local function layoutBar()
	local count = #slotOrder + 1 -- + recall
	bar.Size = UDim2.fromOffset(count * (SLOT_W + SLOT_GAP) - SLOT_GAP, SLOT_H)
	for i, unit in slotOrder do
		local b = slotButtons[unit]
		b.frame.LayoutOrder = i
		b.key.Text = if i <= 9 then tostring(i) elseif i == 10 then "0" else ""
	end
	recallButton.LayoutOrder = 1000
	fitBar()
end

-- Keeps the bar in step with what is unlocked: Zombie first, then each unit
-- in the order it was unlocked. Unlocks reset on death.
local function syncBar()
	local changed = false
	for i = #slotOrder, 1, -1 do
		local unit = slotOrder[i]
		if not unlocked(Config.Summons[unit].Unlock) then
			slotButtons[unit].frame:Destroy()
			slotButtons[unit] = nil
			table.remove(slotOrder, i)
			changed = true
		end
	end
	local function add(unit: string)
		if not slotButtons[unit] and unlocked(Config.Summons[unit].Unlock) then
			slotButtons[unit] = makeSlot(unit)
			table.insert(slotOrder, unit)
			changed = true
		end
	end
	add("Zombie")
	for _, node in TREE.Order do
		add(node)
	end
	if changed then
		layoutBar()
	end
end

-- Refresh ---------------------------------------------------------------------------

local function refreshHint()
	local show = num("ArmyCount") == 0 and num("Spirits") >= unitCost("Zombie")
	hintLabel.Visible = show
	if show then
		local spirits = num("Spirits")
		hintLabel.Text = string.format(
			"You have %d spirit%s! Press 1 (or click Zombie) to raise a Zombie for 1 spirit.",
			spirits,
			if spirits == 1 then "" else "s"
		)
	end
end

local function refreshSlots()
	for unit, b in slotButtons do
		local ready = canSummon(unit)
		b.frame.BackgroundColor3 = if ready then READY else DISABLED
		b.cost.TextTransparency = if ready then 0 else 0.45
		b.stroke.Color = if ready then PURPLE else Color3.fromRGB(70, 60, 90)
	end
end

local function refreshTop()
	countLabel.Text = string.format("Spirits  %d      Army  %d / %d", num("Spirits"), num("ArmyCount"), MAX_UNITS)
end

local function refreshLevel()
	local level = num("Level")
	local nextXp = num("XPNext")
	levelLabel.Text = if nextXp > 0
		then string.format("Level %d   %d / %d XP", level, num("XP"), nextXp)
		else string.format("Level %d (max)", level)
	xpFill.Size = UDim2.fromScale(if nextXp > 0 then math.clamp(num("XP") / nextXp, 0, 1) else 1, 1)
end

local function refreshStats()
	local points = num("StatPoints")
	statsTitle.Text = if points > 0 then string.format("Army stats  (%d to spend)", points) else "Army stats"
	for name, row in statRows do
		row.value.Text = tostring(num("Stat_" .. name))
		row.plus.Visible = points > 0
	end
end

local function refreshTreeButton()
	local points = num("ClassPoints")
	treeButton.Text = if points > 0 then string.format("Unlocks (T)  •  %d", points) else "Unlocks (T)"
end

local function refreshHealth()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local hp = if humanoid then humanoid.Health else 0
	local max = if humanoid then humanoid.MaxHealth else 100
	hpFill.Size = UDim2.fromScale(math.clamp(hp / math.max(max, 1), 0, 1), 1)
	hpLabel.Text = string.format("%d / %d", math.ceil(hp), max)
end

local function refreshAll()
	syncBar()
	refreshSlots()
	refreshHint()
	refreshTop()
	refreshLevel()
	refreshStats()
	refreshTreeButton()
end

-- Build --------------------------------------------------------------------------------

local function buildTop()
	local top = frame(gui, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.fromOffset(320, 36),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
	})
	corner(top)
	countLabel = label(top, "", 18)
end

local function buildVitals()
	local box = frame(gui, {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 12, 1, -12),
		Size = UDim2.fromOffset(260, 70),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
	})
	corner(box)

	local hpBack = frame(box, { Position = UDim2.fromOffset(10, 10), Size = UDim2.new(1, -20, 0, 20), BackgroundColor3 = Color3.fromRGB(60, 20, 20) })
	corner(hpBack, 6)
	hpFill = frame(hpBack, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(200, 50, 60) })
	corner(hpFill, 6)
	hpLabel = label(hpBack, "", 14)
	hpLabel.ZIndex = 2

	levelLabel = label(box, "", 14, { Position = UDim2.fromOffset(10, 34), Size = UDim2.new(1, -20, 0, 16), TextXAlignment = Enum.TextXAlignment.Left })
	local xpBack = frame(box, { Position = UDim2.fromOffset(10, 52), Size = UDim2.new(1, -20, 0, 8), BackgroundColor3 = Color3.fromRGB(40, 30, 60) })
	corner(xpBack, 4)
	xpFill = frame(xpBack, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = PURPLE })
	corner(xpFill, 4)
end

local function buildBar()
	bar = frame(gui, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.fromOffset(SLOT_W, SLOT_H),
		BackgroundTransparency = 1,
	})
	barScale = Instance.new("UIScale")
	barScale.Parent = bar
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(fitBar)
	end
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, SLOT_GAP)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	layout.Parent = bar

	hintLabel = label(gui, 18, {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -SLOT_H - 24),
		Size = UDim2.fromOffset(640, 28),
		TextColor3 = Color3.fromRGB(200, 255, 180),
		TextStrokeTransparency = 0.2,
		Visible = false,
	})

	-- Recall: call the army back to follow you.
	recallButton = Instance.new("TextButton")
	recallButton.Name = "Recall"
	recallButton.Text = ""
	recallButton.AutoButtonColor = true
	recallButton.Size = UDim2.fromOffset(SLOT_W, SLOT_H)
	recallButton.BackgroundColor3 = Color3.fromRGB(35, 50, 70)
	corner(recallButton)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = Color3.fromRGB(100, 160, 230)
	stroke.Parent = recallButton
	recallButton.Parent = bar
	label(recallButton, "R", 14, {
		Position = UDim2.fromOffset(7, 4),
		Size = UDim2.fromOffset(20, 18),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(220, 220, 220),
	})
	label(recallButton, "⟲", 44, { Position = UDim2.fromOffset(0, 14), Size = UDim2.new(1, 0, 0, 56), TextColor3 = Color3.fromRGB(150, 200, 255) })
	label(recallButton, "Recall", 13, { Position = UDim2.fromOffset(0, 72), Size = UDim2.new(1, 0, 0, 18) })
	label(recallButton, "army to you", 11, {
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 0, 16),
		Font = Enum.Font.Gotham,
		TextColor3 = Color3.fromRGB(170, 190, 215),
	})
	recallButton.Activated:Connect(function()
		InputController.recall()
	end)
end

local function buildStats()
	local panel = frame(gui, {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(220, 40 + #PROG.Stats * 34),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.15,
	})
	corner(panel)
	statsTitle = label(panel, "Army stats", 15, { Position = UDim2.fromOffset(0, 6), Size = UDim2.new(1, 0, 0, 24) })

	for i, name in PROG.Stats do
		local row = frame(panel, {
			Position = UDim2.fromOffset(10, 6 + i * 34),
			Size = UDim2.new(1, -20, 0, 28),
			BackgroundTransparency = 1,
		})
		label(row, STAT_LABELS[name] or name, 13, { Size = UDim2.new(0.55, 0, 1, 0), TextXAlignment = Enum.TextXAlignment.Left, Font = Enum.Font.Gotham })
		local value = label(row, "0", 15, { Position = UDim2.fromScale(0.5, 0), Size = UDim2.new(0.3, 0, 1, 0), TextXAlignment = Enum.TextXAlignment.Right })
		local plus = Instance.new("TextButton")
		plus.Text = "+"
		plus.Font = Enum.Font.GothamBold
		plus.TextSize = 18
		plus.TextColor3 = WHITE
		plus.BackgroundColor3 = PURPLE
		plus.AnchorPoint = Vector2.new(1, 0)
		plus.Position = UDim2.fromScale(1, 0)
		plus.Size = UDim2.fromOffset(28, 28)
		plus.Visible = false
		corner(plus, 6)
		plus.Parent = row
		plus.Activated:Connect(function()
			spendStatEvent:FireServer(name)
		end)
		statRows[name] = { value = value, plus = plus }
		table.insert(pulseTargets, plus)
	end
end

local function buildTreeButton()
	treeButton = Instance.new("TextButton")
	treeButton.AnchorPoint = Vector2.new(1, 1)
	treeButton.Position = UDim2.new(1, -12, 1, -12)
	treeButton.Size = UDim2.fromOffset(170, 40)
	treeButton.BackgroundColor3 = READY
	treeButton.Font = Enum.Font.GothamBold
	treeButton.TextSize = 15
	treeButton.TextColor3 = WHITE
	corner(treeButton)
	treeButton.Parent = gui
	treeButton.Activated:Connect(UnlockTree.toggle)
end

-- Pulse the + buttons and the tree button while points are waiting.
local function startPulse()
	task.spawn(function()
		local t = 0
		while true do
			t += task.wait(0.05)
			local glow = (math.sin(t * 5) + 1) / 2
			if num("StatPoints") > 0 then
				for _, g in pulseTargets do
					g.BackgroundColor3 = PURPLE:Lerp(WHITE, glow * 0.45)
				end
			end
			treeButton.BackgroundColor3 = if num("ClassPoints") > 0 then READY:Lerp(PURPLE, glow) else READY
			if hintLabel.Visible then
				hintLabel.Position = UDim2.new(0.5, 0, 1, -SLOT_H - 24 - glow * 6)
			end
		end
	end)
end

-- Start ------------------------------------------------------------------------------------

local function bindHealth(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
	if humanoid then
		humanoid.HealthChanged:Connect(refreshHealth)
		humanoid:GetPropertyChangedSignal("MaxHealth"):Connect(refreshHealth)
	end
	refreshHealth()
end

function Hud.start()
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	summonEvent = remotes:WaitForChild("Summon") :: RemoteEvent
	spendStatEvent = remotes:WaitForChild("SpendStat") :: RemoteEvent
	local unlockEvent = remotes:WaitForChild("Unlock") :: RemoteEvent

	-- Number keys are ours, and the HUD shows health itself.
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)

	gui = Instance.new("ScreenGui")
	gui.Name = "Hud"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	buildTop()
	buildVitals()
	buildBar()
	buildStats()
	buildTreeButton()
	UnlockTree.build(gui, unlockEvent)
	gui.Parent = player:WaitForChild("PlayerGui")

	PlacementController.setCallbacks(flashFail, canSummon)

	refreshAll()
	player.AttributeChanged:Connect(refreshAll)
	player.CharacterAdded:Connect(bindHealth)
	if player.Character then
		task.spawn(bindHealth, player.Character)
	end
	startPulse()

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		local index = NUMBER_KEYS[input.KeyCode]
		if index then
			local unit = slotOrder[index]
			if unit then
				trySummon(unit)
			end
		elseif input.KeyCode == Enum.KeyCode.T then
			UnlockTree.toggle()
		end
	end)
end

return Hud
