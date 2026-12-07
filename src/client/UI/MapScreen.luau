--!strict
-- Full-screen map (M to open / close), drawn once from the server's grid.
-- Shows terrain, villages, cities (coloured by who holds them) and your own
-- position as an arrow. Other players are not shown.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Grid = require(ReplicatedStorage.Shared.Grid)
local MapData = require(script.Parent.Parent.MapData)
local CityHud = require(script.Parent.CityHud)

local player = Players.LocalPlayer
local SIZE = Grid.Size
local C = Grid.Cell

local COLORS: { [number]: Color3 } = {
	[C.Forest] = Color3.fromRGB(40, 110, 50),
	[C.Water] = Color3.fromRGB(50, 110, 210),
	[C.Mountain] = Color3.fromRGB(130, 130, 135),
	[C.Village] = Color3.fromRGB(215, 190, 130),
	[C.Bridge] = Color3.fromRGB(140, 90, 50),
	[C.CityWall] = Color3.fromRGB(60, 60, 66),
}
local GRASS = Color3.fromRGB(95, 170, 80)

local MapScreen = {}

local gui: ScreenGui
local mapFrame: Frame
local arrow: TextLabel
local built = false
local cityMarkers: { [Folder]: { ring: Frame, stroke: UIStroke, label: TextLabel } } = {}

local WORLD_SIZE = SIZE * Grid.CellSize

local function addCityMarker(info: Folder)
	local x, z, r = info:GetAttribute("X"), info:GetAttribute("Z"), info:GetAttribute("Radius")
	if typeof(x) ~= "number" or typeof(z) ~= "number" or typeof(r) ~= "number" then
		return
	end
	local ring = Instance.new("Frame")
	ring.AnchorPoint = Vector2.new(0.5, 0.5)
	ring.Position = UDim2.fromScale((x + Grid.HalfExtent) / WORLD_SIZE, (z + Grid.HalfExtent) / WORLD_SIZE)
	ring.Size = UDim2.fromScale(r * 2 / WORLD_SIZE, r * 2 / WORLD_SIZE)
	ring.BackgroundTransparency = 0.6
	ring.BorderSizePixel = 0
	ring.ZIndex = 2
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0.5, 0)
	c.Parent = ring
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.Parent = ring
	local label = Instance.new("TextLabel")
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Size = UDim2.fromOffset(120, 18)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextSize = 13
	label.TextColor3 = Color3.new(1, 1, 1)
	label.TextStrokeTransparency = 0.3
	label.Text = CityHud.titleOf(info)
	label.ZIndex = 3
	label.Parent = ring
	ring.Parent = mapFrame
	cityMarkers[info] = { ring = ring, stroke = stroke, label = label }
end

local function build()
	local cells = MapData.getCells()
	if not cells or built then
		return
	end
	built = true
	for _, cellType in { C.Forest, C.Water, C.Mountain, C.Village, C.Bridge, C.CityWall } do
		for _, r in Grid.greedyRects(function(cx, cz)
			return Grid.get(cells, cx, cz) == cellType
		end) do
			local f = Instance.new("Frame")
			f.BorderSizePixel = 0
			f.BackgroundColor3 = COLORS[cellType]
			f.Position = UDim2.fromScale((r.cx - 1) / SIZE, (r.cz - 1) / SIZE)
			f.Size = UDim2.fromScale(r.w / SIZE, r.h / SIZE)
			f.Parent = mapFrame
		end
	end
	arrow.ZIndex = 4
	CityHud.waitForCities()
	for _, info in CityHud.getCities() do
		addCityMarker(info)
	end
end

local function update()
	if not gui.Enabled then
		return
	end
	for info, m in cityMarkers do
		local color = CityHud.colorFor(info)
		m.ring.BackgroundColor3 = color
		m.stroke.Color = color
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		arrow.Visible = false
		return
	end
	arrow.Visible = true
	local p = root.Position
	arrow.Position = UDim2.fromScale((p.X + Grid.HalfExtent) / (SIZE * Grid.CellSize), (p.Z + Grid.HalfExtent) / (SIZE * Grid.CellSize))
	local look = root.CFrame.LookVector
	arrow.Rotation = math.deg(math.atan2(look.X, -look.Z)) -- 0 = north (up)
end

function MapScreen.toggle()
	gui.Enabled = not gui.Enabled
	if gui.Enabled then
		build()
	end
end

function MapScreen.start()
	gui = Instance.new("ScreenGui")
	gui.Name = "MapScreen"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 20
	gui.Enabled = false

	local dim = Instance.new("Frame")
	dim.Size = UDim2.fromScale(1, 1)
	dim.BackgroundColor3 = Color3.new(0, 0, 0)
	dim.BackgroundTransparency = 0.35
	dim.BorderSizePixel = 0
	dim.Parent = gui

	mapFrame = Instance.new("Frame")
	mapFrame.AnchorPoint = Vector2.new(0.5, 0.5)
	mapFrame.Position = UDim2.fromScale(0.5, 0.5)
	mapFrame.Size = UDim2.fromScale(0.85, 0.85)
	mapFrame.BackgroundColor3 = GRASS
	mapFrame.BorderSizePixel = 0
	mapFrame.ClipsDescendants = true
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = mapFrame
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = Color3.fromRGB(150, 110, 255)
	stroke.Parent = mapFrame
	mapFrame.Parent = gui

	arrow = Instance.new("TextLabel")
	arrow.AnchorPoint = Vector2.new(0.5, 0.5)
	arrow.Size = UDim2.fromOffset(26, 26)
	arrow.BackgroundTransparency = 1
	arrow.Text = "▲"
	arrow.TextSize = 24
	arrow.Font = Enum.Font.GothamBold
	arrow.TextColor3 = Color3.new(1, 1, 1)
	arrow.TextStrokeTransparency = 0
	arrow.ZIndex = 3
	arrow.Parent = mapFrame

	local hint = Instance.new("TextLabel")
	hint.AnchorPoint = Vector2.new(0.5, 1)
	hint.Position = UDim2.new(0.5, 0, 1, -8)
	hint.Size = UDim2.fromOffset(300, 24)
	hint.BackgroundTransparency = 1
	hint.Text = "N ↑     M to close"
	hint.TextColor3 = Color3.new(1, 1, 1)
	hint.Font = Enum.Font.GothamBold
	hint.TextSize = 16
	hint.Parent = gui

	gui.Parent = player:WaitForChild("PlayerGui")
	MapData.onReady(build)

	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.M then
			MapScreen.toggle()
		end
	end)
	RunService.RenderStepped:Connect(update)
end

return MapScreen
