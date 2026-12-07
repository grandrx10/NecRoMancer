--!strict
-- The unlock tree: a large, centred, draggable window. The necromancer sits
-- in a glowing circle in the middle and the branches grow outwards on every
-- side:
--
--                 Flame  Catapult  Ice
--                       Archer
--   Rider - Knight
--           Brute - Sword  (O)  Tower - Wall
--                       Wizard
--                     Ice Wizard
--
-- Each node shows a turning 3D portrait of its unit, its stats and cost;
-- clicking an affordable node spends class points on it. Lines light up as
-- you unlock along a branch.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local UnitPreview = require(script.Parent.UnitPreview)

local TREE = Config.SkillTree
local player = Players.LocalPlayer

local BG_TOP = Color3.fromRGB(34, 20, 54)
local BG_BOTTOM = Color3.fromRGB(10, 6, 18)
local NODE_BG = Color3.fromRGB(30, 22, 44)
local LOCKED = Color3.fromRGB(85, 80, 100)
local AVAILABLE = Color3.fromRGB(170, 120, 255)
local OWNED = Color3.fromRGB(90, 230, 140)
local LINE_DIM = Color3.fromRGB(60, 52, 80)
local WHITE = Color3.new(1, 1, 1)

local WIDTH, HEIGHT = 1300, 990
local HEADER = 64
local NODE_W, NODE_H = 136, 168
local CIRCLE = 150 -- diameter of the centre circle
-- The centre sits left of the middle: the Sword branch is the longest.
local CENTER = Vector2.new(740, HEADER + (HEIGHT - HEADER) / 2)

-- Node positions relative to the centre circle.
local POSITIONS: { [string]: Vector2 } = {
	Sword = Vector2.new(-235, 0),
	Brute = Vector2.new(-420, 105),
	Knight = Vector2.new(-420, -105),
	Rider = Vector2.new(-600, -105),
	Archer = Vector2.new(0, -190),
	FlameArcher = Vector2.new(-185, -345),
	Catapult = Vector2.new(0, -370),
	IceArcher = Vector2.new(185, -345),
	Wizard = Vector2.new(0, 190),
	IceWizard = Vector2.new(0, 370),
	Tower = Vector2.new(235, 0),
	Wall = Vector2.new(420, 0),
}
-- Faint guide rings through the first and second steps of each branch.
local RINGS = { Vector2.new(235, 190), Vector2.new(420, 360) }

type Node = {
	button: TextButton,
	stroke: UIStroke,
	status: TextLabel,
	line: Frame,
}

local UnlockTree = {}

local unlockEvent: RemoteEvent
local panel: Frame
local pointsLabel: TextLabel
local centerPoints: TextLabel
local nodes: { [string]: Node } = {}

local function num(name: string): number
	local v = player:GetAttribute(name)
	return if typeof(v) == "number" then v else 0
end

local function isUnlocked(node: string?): boolean
	return node == nil or player:GetAttribute("Unlocked_" .. node) == true
end

local function make(className: string, parent: Instance?, props: { [string]: any }): any
	local inst: any = Instance.new(className)
	if inst:IsA("GuiObject") then
		inst.BorderSizePixel = 0
	end
	for k, v in props do
		inst[k] = v
	end
	inst.Parent = parent
	return inst
end

local function corner(parent: Instance, radius: UDim)
	make("UICorner", parent, { CornerRadius = radius })
end

local function text(parent: Instance, s: string, size: number, props: { [string]: any }?): TextLabel
	local l = make("TextLabel", parent, {
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = size,
		TextColor3 = WHITE,
		Text = s,
		Size = UDim2.fromScale(1, 1),
	})
	if props then
		for k, v in props do
			l[k] = v
		end
	end
	return l
end

-- A one-line summary of a unit's stats.
local function statLine(name: string): string
	local u = (Config.Units :: any)[name]
	if name == "Wall" then
		return string.format("%d HP - blocks everyone", u.Health)
	end
	local parts = { string.format("%d HP", u.Health) }
	if u.BurnTime then
		table.insert(parts, string.format("burns %d over %ds", u.Damage, u.BurnTime))
	else
		table.insert(parts, string.format("%g dmg/s", math.round(u.Damage / u.AttackInterval * 10) / 10))
	end
	if u.SplashRadius then
		table.insert(parts, "area")
	end
	if u.Range and u.Range > 5 then
		table.insert(parts, string.format("range %d", u.Range))
	end
	return table.concat(parts, " - ")
end

local BLURBS: { [string]: string } = {
	Sword = "A zombie with a sword.",
	Brute = "Slams the ground, knocking foes back.",
	Knight = "Armoured, with sword and shield.",
	Rider = "A knight on horseback. 20% faster.",
	Archer = "Shoots arrows from range.",
	FlameArcher = "Flaming arrows set foes burning.",
	IceArcher = "Icy arrows slow foes by half for 2s.",
	Catapult = "Lobs boulders from twice archer range.",
	Wizard = "Charges up fireballs that splash.",
	IceWizard = "Ice blasts slow all hit by half for 2s.",
	Tower = "Placed at the cursor. Never moves.",
	Wall = "Joins your towers. Nobody passes.",
}

local function nodeCenter(name: string): Vector2
	return CENTER + (POSITIONS[name] or Vector2.zero)
end

-- A straight line between two points (panel offsets), drawn under the nodes.
local function line(from: Vector2, to: Vector2, thickness: number): Frame
	local mid = (from + to) / 2
	local delta = to - from
	return make("Frame", panel, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(mid.X, mid.Y),
		Size = UDim2.fromOffset(thickness, delta.Magnitude),
		Rotation = math.deg(math.atan2(-delta.X, delta.Y)),
		BackgroundColor3 = LINE_DIM,
		ZIndex = 2,
	})
end

local function buildNode(name: string)
	local def = TREE.Nodes[name]
	local c = nodeCenter(name)
	local parentCenter = if def.Requires then nodeCenter(def.Requires :: string) else CENTER
	local l = line(parentCenter, c, 5)

	local button: TextButton = make("TextButton", panel, {
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(c.X, c.Y),
		Size = UDim2.fromOffset(NODE_W, NODE_H),
		BackgroundColor3 = NODE_BG,
		ZIndex = 3,
	})
	corner(button, UDim.new(0, 14))
	make("UIGradient", button, {
		Rotation = 90,
		Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(150, 150, 170)),
	})
	local stroke: UIStroke = make("UIStroke", button, {
		Thickness = 3,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = LOCKED,
	})

	-- Portrait.
	local portraitBack = make("Frame", button, {
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 70),
		BackgroundColor3 = Color3.fromRGB(16, 12, 24),
		ZIndex = 3,
	})
	corner(portraitBack, UDim.new(0, 10))
	local preview = UnitPreview.create(name, portraitBack, true)
	preview.Size = UDim2.fromScale(1, 1)
	preview.ZIndex = 4

	local unitStats = (Config.Units :: any)[name]
	local title = text(button, Config.Summons[name].Title, 14, {
		Position = UDim2.fromOffset(4, 81),
		Size = UDim2.new(1, -8, 0, 17),
		TextScaled = true,
		ZIndex = 4,
	})
	make("UITextSizeConstraint", title, { MaxTextSize = 14 })
	local stats = text(button, statLine(name), 10, {
		Position = UDim2.fromOffset(4, 99),
		Size = UDim2.new(1, -8, 0, 13),
		Font = Enum.Font.Gotham,
		TextScaled = true,
		TextColor3 = Color3.fromRGB(200, 195, 215),
		ZIndex = 4,
	})
	make("UITextSizeConstraint", stats, { MaxTextSize = 10 })
	text(button, (BLURBS[name] or "") .. string.format(" %d spirits.", unitStats.Cost), 10, {
		Position = UDim2.fromOffset(6, 113),
		Size = UDim2.new(1, -12, 0, 30),
		Font = Enum.Font.Gotham,
		TextWrapped = true,
		TextColor3 = Color3.fromRGB(160, 155, 180),
		ZIndex = 4,
	})
	local status = text(button, "", 11, { Position = UDim2.fromOffset(0, 146), Size = UDim2.new(1, 0, 0, 16), ZIndex = 4 })

	button.MouseEnter:Connect(function()
		TweenService:Create(button, TweenInfo.new(0.12), { BackgroundColor3 = Color3.fromRGB(48, 36, 70) }):Play()
	end)
	button.MouseLeave:Connect(function()
		TweenService:Create(button, TweenInfo.new(0.12), { BackgroundColor3 = NODE_BG }):Play()
	end)
	button.Activated:Connect(function()
		if isUnlocked(name) then
			return
		end
		if isUnlocked(def.Requires) and num("ClassPoints") >= def.Cost then
			unlockEvent:FireServer(name)
		else
			-- Shake to say no.
			local home = button.Position
			local shake = TweenService:Create(button, TweenInfo.new(0.05, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, 3, true), {
				Position = home + UDim2.fromOffset(6, 0),
			})
			shake.Completed:Connect(function()
				button.Position = home
			end)
			shake:Play()
		end
	end)

	nodes[name] = { button = button, stroke = stroke, status = status, line = l }
end

-- The glowing centre circle, with faint guide rings around it.
local function buildCenter()
	for i, r in RINGS do
		local ring = make("Frame", panel, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(CENTER.X, CENTER.Y),
			Size = UDim2.fromOffset(r.X * 2, r.Y * 2),
			BackgroundTransparency = 1,
			ZIndex = 1,
		})
		corner(ring, UDim.new(0.5, 0))
		make("UIStroke", ring, { Thickness = 1, Color = AVAILABLE, Transparency = 0.75 + i * 0.07 })
	end

	local glow = make("Frame", panel, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(CENTER.X, CENTER.Y),
		Size = UDim2.fromOffset(CIRCLE + 36, CIRCLE + 36),
		BackgroundColor3 = AVAILABLE,
		BackgroundTransparency = 0.85,
		ZIndex = 2,
	})
	corner(glow, UDim.new(0.5, 0))

	local circle = make("Frame", panel, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(CENTER.X, CENTER.Y),
		Size = UDim2.fromOffset(CIRCLE, CIRCLE),
		BackgroundColor3 = WHITE,
		ZIndex = 4,
	})
	corner(circle, UDim.new(0.5, 0))
	make("UIGradient", circle, {
		Rotation = 90,
		Color = ColorSequence.new(Color3.fromRGB(90, 50, 150), Color3.fromRGB(30, 15, 55)),
	})
	local ringStroke: UIStroke = make("UIStroke", circle, { Thickness = 5, Color = WHITE })
	local ringGradient: UIGradient = make("UIGradient", ringStroke, {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, AVAILABLE),
			ColorSequenceKeypoint.new(0.5, OWNED),
			ColorSequenceKeypoint.new(1, AVAILABLE),
		}),
	})

	local portrait = make("Frame", circle, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(76, 60),
		BackgroundTransparency = 1,
		ZIndex = 5,
	})
	local preview = UnitPreview.create("Zombie", portrait, true)
	preview.Size = UDim2.fromScale(1, 1)
	preview.ZIndex = 5
	text(circle, "NECROMANCER", 14, { Position = UDim2.fromOffset(0, 72), Size = UDim2.new(1, 0, 0, 18), ZIndex = 5 })
	centerPoints = text(circle, "", 12, {
		Position = UDim2.fromOffset(0, 92),
		Size = UDim2.new(1, 0, 0, 30),
		Font = Enum.Font.Gotham,
		TextWrapped = true,
		ZIndex = 5,
	})

	-- Animate: the ring's colours chase around, and the glow breathes.
	local t = 0
	RunService.RenderStepped:Connect(function(dt)
		if not panel.Visible then
			return
		end
		t += dt
		ringGradient.Rotation = (t * 60) % 360
		glow.BackgroundTransparency = 0.8 + math.sin(t * 2) * 0.08
	end)
end

-- Drag the window by its header.
local function makeDraggable(handle: GuiObject)
	local dragging = false
	local dragStart = Vector2.zero
	local startPos = panel.Position
	handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = Vector2.new(input.Position.X, input.Position.Y)
			startPos = panel.Position
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = Vector2.new(input.Position.X, input.Position.Y) - dragStart
			panel.Position = startPos + UDim2.fromOffset(delta.X, delta.Y)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
end

function UnlockTree.refresh()
	if not panel then
		return
	end
	local points = num("ClassPoints")
	local pointsText = string.format("%d class point%s", points, if points == 1 then "" else "s")
	pointsLabel.Text = pointsText
	pointsLabel.TextColor3 = if points > 0 then AVAILABLE else Color3.fromRGB(150, 145, 165)
	centerPoints.Text = string.format("Level %d\n%s", num("Level"), pointsText)
	for name, node in nodes do
		local def = TREE.Nodes[name]
		local status, color
		if isUnlocked(name) then
			status, color = "UNLOCKED", OWNED
		elseif not isUnlocked(def.Requires) then
			status, color = "Needs " .. Config.Summons[def.Requires :: string].Title, LOCKED
		elseif points >= def.Cost then
			status, color = string.format("Click to unlock (%d)", def.Cost), AVAILABLE
		else
			status, color = string.format("Costs %d class point%s", def.Cost, if def.Cost == 1 then "" else "s"), LOCKED
		end
		node.status.Text = status
		node.status.TextColor3 = color
		node.stroke.Color = color
		node.line.BackgroundColor3 = if isUnlocked(name)
			then OWNED
			elseif isUnlocked(def.Requires) then AVAILABLE:Lerp(LINE_DIM, 0.4)
			else LINE_DIM
	end
end

function UnlockTree.isOpen(): boolean
	return panel ~= nil and panel.Visible
end

function UnlockTree.setOpen(open: boolean)
	if open == panel.Visible then
		return
	end
	if open then
		UnlockTree.refresh()
		panel.Visible = true
		-- Shrink to fit small screens, then pop open.
		local scale = panel:FindFirstChildOfClass("UIScale") :: UIScale
		local camera = workspace.CurrentCamera
		local view = if camera then camera.ViewportSize else Vector2.new(WIDTH, HEIGHT)
		local fit = math.min(1, (view.X - 40) / WIDTH, (view.Y - 40) / HEIGHT)
		scale.Scale = fit * 0.9
		TweenService:Create(scale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = fit }):Play()
	else
		panel.Visible = false
	end
end

function UnlockTree.toggle()
	UnlockTree.setOpen(not panel.Visible)
end

function UnlockTree.build(gui: ScreenGui, unlock: RemoteEvent)
	unlockEvent = unlock

	panel = make("Frame", gui, {
		Name = "UnlockTree",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		BackgroundColor3 = WHITE,
		Active = true, -- clicks on the window don't reach the map
		ClipsDescendants = true, -- the outer guide ring runs past the edges
		Visible = false,
		ZIndex = 10, -- above the rest of the HUD
	})
	corner(panel, UDim.new(0, 18))
	make("UIGradient", panel, { Rotation = 90, Color = ColorSequence.new(BG_TOP, BG_BOTTOM) })
	make("UIStroke", panel, { Thickness = 2, Color = Color3.fromRGB(120, 80, 190), Transparency = 0.2 })
	make("UIScale", panel, { Scale = 1 })

	-- Header: title, points, close. Drag it to move the window.
	local header = make("Frame", panel, {
		Size = UDim2.new(1, 0, 0, HEADER),
		BackgroundTransparency = 1,
		Active = true,
		ZIndex = 2,
	})
	text(header, "NECROMANTIC UNLOCKS", 30, {
		Font = Enum.Font.Creepster,
		Position = UDim2.fromOffset(24, 8),
		Size = UDim2.new(0.5, 0, 0, 36),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(200, 160, 255),
		ZIndex = 3,
	})
	text(header, "Drag here to move - T to close", 12, {
		Font = Enum.Font.Gotham,
		Position = UDim2.fromOffset(26, 42),
		Size = UDim2.new(0.6, 0, 0, 14),
		TextXAlignment = Enum.TextXAlignment.Left,
		TextColor3 = Color3.fromRGB(140, 130, 165),
		ZIndex = 3,
	})
	pointsLabel = text(header, "", 20, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -64, 0, 16),
		Size = UDim2.fromOffset(240, 30),
		TextXAlignment = Enum.TextXAlignment.Right,
		ZIndex = 3,
	})
	local close: TextButton = make("TextButton", header, {
		Text = "X",
		Font = Enum.Font.GothamBold,
		TextSize = 18,
		TextColor3 = WHITE,
		BackgroundColor3 = Color3.fromRGB(70, 40, 90),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 16),
		Size = UDim2.fromOffset(34, 34),
		ZIndex = 3,
	})
	corner(close, UDim.new(0.5, 0))
	close.Activated:Connect(function()
		UnlockTree.setOpen(false)
	end)
	make("Frame", panel, {
		Position = UDim2.fromOffset(20, HEADER),
		Size = UDim2.new(1, -40, 0, 1),
		BackgroundColor3 = Color3.fromRGB(90, 60, 140),
		ZIndex = 2,
	})
	makeDraggable(header)

	buildCenter()
	for _, name in TREE.Order do
		buildNode(name)
	end

	player.AttributeChanged:Connect(UnlockTree.refresh)
	UnlockTree.refresh()
end

return UnlockTree
