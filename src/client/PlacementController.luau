--!strict
-- Placing Towers and Walls at the cursor, with a preview.
--
-- Tower: a ghost follows the cursor; click (or drag from the summon button
--   and release) to place it.
-- Wall: click (or press) to set the first end, then drag and release, or
--   click again, to set the second end. Ends near your own towers snap onto
--   them. Length is capped at Config.Units.Wall.MaxLength.
-- Right click, Escape, or pressing the same hotkey again cancels.
-- Green preview = valid, red = can't place there (too far, blocked terrain,
-- too short, towers too far apart, or not enough spirits / army full).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local MapData = require(script.Parent.MapData)
local UnitRenderer = require(script.Parent.UnitRenderer)

local WALL = Config.Units.Wall
local TOWER = Config.Units.Tower
local MAX_DIST = Config.Placement.MaxDistance
local VALID = Color3.fromRGB(80, 220, 110)
local INVALID = Color3.fromRGB(230, 60, 60)
local PARK = CFrame.new(0, -1000, 0)

local player = Players.LocalPlayer

local PlacementController = {}

local summonEvent: RemoteEvent
local activeSlot: string? = nil -- unit name being placed (Config.Summons key)
local activeUnit: string? = nil
local wallStart: Vector3? = nil
local wallStartSnapped = false
local ghost: BasePart
local startMarker: BasePart
local rangeRing: BasePart

local onFail: (slot: string) -> () = function() end
local canSummon: (slot: string) -> boolean = function()
	return true
end

function PlacementController.setCallbacks(fail: (slot: string) -> (), can: (slot: string) -> boolean)
	onFail = fail
	canSummon = can
end

function PlacementController.isActive(): boolean
	return activeSlot ~= nil
end

local function makeGhost(name: string): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.SmoothPlastic -- solid enough to read clearly
	p.Transparency = 0.35
	p.CFrame = PARK
	p.Parent = workspace
	return p
end

local function hide()
	ghost.CFrame = PARK
	startMarker.CFrame = PARK
	rangeRing.CFrame = PARK
end

function PlacementController.cancel()
	activeSlot, activeUnit, wallStart = nil, nil, nil
	wallStartSnapped = false
	hide()
end

-- Starts placing a unit ("Tower" or "Wall"). Toggles off if already placing it.
function PlacementController.begin(slot: string)
	if activeSlot == slot then
		PlacementController.cancel()
		return
	end
	local info = Config.Summons[slot]
	if not info or not info.Placed then
		return
	end
	activeSlot, activeUnit, wallStart = slot, slot, nil
	wallStartSnapped = false
end

local function getRoot(): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function mouseGroundPoint(): Vector3?
	local camera = workspace.CurrentCamera
	if not camera then
		return nil
	end
	local mouse = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
	if math.abs(ray.Direction.Y) < 1e-4 then
		return nil
	end
	local t = -ray.Origin.Y / ray.Direction.Y
	if t < 0 then
		return nil
	end
	return ray.Origin + ray.Direction * t
end

local function mouseOverButton(): boolean
	local mouse = UserInputService:GetMouseLocation()
	local inset = GuiService:GetGuiInset()
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return false
	end
	for _, gui in playerGui:GetGuiObjectsAtPosition(mouse.X - inset.X, mouse.Y - inset.Y) do
		if gui:IsA("GuiButton") and gui.Visible then
			return true
		end
	end
	return false
end

-- Own tower within snap range of a point -> its position.
local function snapToTower(point: Vector3): (Vector3, boolean)
	local best = WALL.TowerSnapRadius
	local result, snapped = point, false
	for _, e in UnitRenderer.getEntries() do
		if e.friendly and e.kind == Snapshot.Kind.Tower and e.state ~= Snapshot.State.Dead then
			local d = math.sqrt((e.x - point.X) ^ 2 + (e.z - point.Z) ^ 2)
			if d <= best then
				best, result, snapped = d, Vector3.new(e.x, 0, e.z), true
			end
		end
	end
	return result, snapped
end

local function inRange(root: BasePart, p: Vector3): boolean
	local r = root.Position
	return (p.X - r.X) ^ 2 + (p.Z - r.Z) ^ 2 <= MAX_DIST * MAX_DIST and MapData.isWalkable(p.X, p.Z)
end

-- Works out the wall the player would get right now: end point and validity.
local function planWall(root: BasePart, cursor: Vector3): (Vector3, boolean)
	local start = wallStart :: Vector3
	local finish, snapped = snapToTower(cursor)
	local delta = Vector3.new(finish.X - start.X, 0, finish.Z - start.Z)
	local length = delta.Magnitude
	local ok = true
	if length > WALL.MaxLength then
		if snapped and wallStartSnapped then
			ok = false -- those towers are too far apart to join
		else
			finish = start + delta.Unit * WALL.MaxLength
			length = WALL.MaxLength
		end
	end
	if length < WALL.MinLength then
		ok = false
	end
	ok = ok and inRange(root, start) and inRange(root, finish)
	return finish, ok
end

local function place(root: BasePart, cursor: Vector3)
	local slot = activeSlot :: string
	if activeUnit == "Tower" then
		if inRange(root, cursor) and canSummon(slot) then
			summonEvent:FireServer(slot, cursor.X, cursor.Z)
			PlacementController.cancel()
		else
			onFail(slot)
		end
	elseif activeUnit == "Wall" then
		if not wallStart then
			local start, snapped = snapToTower(cursor)
			if inRange(root, start) then
				wallStart, wallStartSnapped = start, snapped
			else
				onFail(slot)
			end
			return
		end
		local start = wallStart :: Vector3
		local finish, ok = planWall(root, cursor)
		if (finish - start).Magnitude < WALL.MinLength then
			return -- a click without a drag: wait for the second click
		end
		if ok and canSummon(slot) then
			summonEvent:FireServer(slot, start.X, start.Z, finish.X, finish.Z)
			PlacementController.cancel()
		else
			onFail(slot)
		end
	end
end

local function onRender()
	if not activeSlot then
		return
	end
	local root = getRoot()
	local cursor = mouseGroundPoint()
	if not (root and cursor) then
		hide()
		return
	end
	local slot = activeSlot :: string
	local affordable = canSummon(slot)
	local r = root.Position
	rangeRing.CFrame = CFrame.new(r.X, 0.15, r.Z) * CFrame.Angles(0, 0, math.pi / 2)

	if activeUnit == "Tower" then
		local ok = affordable and inRange(root, cursor)
		ghost.Size = Vector3.new(TOWER.Radius * 2, 10, TOWER.Radius * 2) -- pillar plus the zombie on top
		ghost.CFrame = CFrame.new(cursor.X, 5, cursor.Z)
		ghost.Color = if ok then VALID else INVALID
		startMarker.CFrame = PARK
	else
		if not wallStart then
			local start = snapToTower(cursor)
			local ok = affordable and inRange(root, start)
			startMarker.Color = if ok then VALID else INVALID
			startMarker.CFrame = CFrame.new(start.X, WALL.Height / 2, start.Z)
			ghost.CFrame = PARK
		else
			local start = wallStart :: Vector3
			local finish, ok = planWall(root, cursor)
			ok = ok and affordable
			local length = math.max((finish - start).Magnitude, 0.2)
			local mid = (start + finish) / 2
			ghost.Size = Vector3.new(WALL.Thickness, WALL.Height, length)
			ghost.CFrame = CFrame.lookAt(Vector3.new(mid.X, WALL.Height / 2, mid.Z), Vector3.new(finish.X, WALL.Height / 2, finish.Z))
			ghost.Color = if ok then VALID else INVALID
			startMarker.Color = ghost.Color
			startMarker.CFrame = CFrame.new(start.X, WALL.Height / 2, start.Z)
		end
	end
end

local function onInputBegan(input: InputObject, processed: boolean)
	if not activeSlot then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape or input.UserInputType == Enum.UserInputType.MouseButton2 then
		PlacementController.cancel()
		return
	end
	if processed then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 and activeUnit == "Wall" and not wallStart then
		local root, cursor = getRoot(), mouseGroundPoint()
		if root and cursor then
			place(root, cursor) -- sets the first end
		end
	end
end

local function onInputEnded(input: InputObject, _processed: boolean)
	if not activeSlot or input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end
	if mouseOverButton() then
		return -- released over the HUD (e.g. the click that opened placement)
	end
	local root, cursor = getRoot(), mouseGroundPoint()
	if root and cursor then
		place(root, cursor)
	end
end

function PlacementController.start()
	summonEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Summon") :: RemoteEvent
	ghost = makeGhost("PlacementGhost")
	startMarker = makeGhost("PlacementStart")
	startMarker.Size = Vector3.new(1, WALL.Height, 1)
	rangeRing = makeGhost("PlacementRange")
	rangeRing.Shape = Enum.PartType.Cylinder
	rangeRing.Material = Enum.Material.Neon
	rangeRing.Color = Color3.fromRGB(150, 110, 255)
	rangeRing.Transparency = 0.85
	rangeRing.Size = Vector3.new(0.1, MAX_DIST * 2, MAX_DIST * 2)

	UserInputService.InputBegan:Connect(onInputBegan)
	UserInputService.InputEnded:Connect(onInputEnded)
	player.CharacterAdded:Connect(PlacementController.cancel)
	RunService.RenderStepped:Connect(onRender)
end

return PlacementController
