--!strict
-- Keyboard and mouse controls.
--   WASD        move (fixed compass directions: W = north = -Z)
--   Left click  send the army to guard that spot
--   Hold left   the army follows the cursor; releasing leaves it guarding there
--   Space / R   recall the army to follow the necromancer (also the HUD button)
-- Roblox's default controls are disabled so Space and WASD are ours.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)
local PlacementController = require(script.Parent.PlacementController)

local ARMY = Config.Army

local player = Players.LocalPlayer

local InputController = {}

local NORTH = Vector3.new(0, 0, -1)
local EAST = Vector3.new(1, 0, 0)
local GROUND_Y = 0

local commandEvent: RemoteEvent
local marker: BasePart

-- Knockback from a Brute's slam, applied over a few frames.
local knockVelocity = Vector3.zero
local KNOCK_DECAY = 8 -- per second

local mouseDownAt: number? = nil
local holding = false
local lastCursorSend = 0

-- Movement ----------------------------------------------------------------------

local function readMoveVector(): Vector3
	if UserInputService:GetFocusedTextBox() then
		return Vector3.zero
	end
	local move = Vector3.zero
	if UserInputService:IsKeyDown(Enum.KeyCode.W) then
		move += NORTH
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.S) then
		move -= NORTH
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) then
		move += EAST
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.A) then
		move -= EAST
	end
	if move.Magnitude > 0 then
		move = move.Unit
	end
	return move
end

local function disableDefaultControls()
	local playerScripts = player:WaitForChild("PlayerScripts")
	local playerModule = require(playerScripts:WaitForChild("PlayerModule") :: ModuleScript) :: any
	playerModule:GetControls():Disable()
end

-- Army commands -------------------------------------------------------------------

-- Where the mouse points on the ground plane.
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
	local t = (GROUND_Y - ray.Origin.Y) / ray.Direction.Y
	if t < 0 then
		return nil
	end
	return ray.Origin + ray.Direction * t
end

local groundParams = RaycastParams.new()
groundParams.FilterType = Enum.RaycastFilterType.Exclude
groundParams.IgnoreWater = true

-- Height of the visible ground surface (map parts, bridges, plazas...) under a point.
local function surfaceY(x: number, z: number): number
	local ignore: { Instance } = { marker }
	local units = workspace:FindFirstChild("UnitVisuals")
	if units then
		table.insert(ignore, units)
	end
	if player.Character then
		table.insert(ignore, player.Character)
	end
	groundParams.FilterDescendantsInstances = ignore
	local hit = workspace:Raycast(Vector3.new(x, 60, z), Vector3.new(0, -120, 0), groundParams)
	return if hit then hit.Position.Y else GROUND_Y
end

local function showMarker(point: Vector3?)
	if point then
		-- Sits clearly above whatever surface is there, so it never z-fights.
		marker.CFrame = CFrame.new(point.X, surfaceY(point.X, point.Z) + 0.2, point.Z) * CFrame.Angles(0, 0, math.pi / 2)
		marker.Transparency = 0.35
	else
		marker.Transparency = 1
	end
end

local function sendCommand(command: string, point: Vector3?)
	if point then
		commandEvent:FireServer(command, point.X, point.Z)
	else
		commandEvent:FireServer(command)
	end
end

local function hasLiveCharacter(): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

local function onInputBegan(input: InputObject, processed: boolean)
	if processed then
		return -- clicks on HUD buttons etc.
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 and not PlacementController.isActive() then
		mouseDownAt = os.clock()
		holding = false
	end
end

local function onInputEnded(input: InputObject, _processed: boolean)
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 or mouseDownAt == nil then
		return
	end
	mouseDownAt = nil
	holding = false
	if not hasLiveCharacter() then
		return
	end
	local point = mouseGroundPoint()
	if point then
		sendCommand("guard", point)
		showMarker(point)
	end
end

-- Calls the army back to follow the necromancer.
function InputController.recall()
	mouseDownAt = nil
	holding = false
	sendCommand("recall", nil)
	showMarker(nil)
end

local function onRecall(_name: string, state: Enum.UserInputState, _input: InputObject)
	if state == Enum.UserInputState.Begin and not UserInputService:GetFocusedTextBox() then
		InputController.recall()
	end
	return Enum.ContextActionResult.Sink
end

local knockParams = RaycastParams.new()
knockParams.FilterType = Enum.RaycastFilterType.Exclude

local function applyKnockback(character: Model, dt: number)
	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not root then
		knockVelocity = Vector3.zero
		return
	end
	local step = knockVelocity * dt
	knockParams.FilterDescendantsInstances = { character }
	-- Stop at walls, houses and mountains.
	if not workspace:Raycast(root.Position, step.Unit * (step.Magnitude + 1.5), knockParams) then
		root.CFrame += step
	else
		knockVelocity = Vector3.zero
	end
	knockVelocity *= math.exp(-KNOCK_DECAY * dt)
	if knockVelocity.Magnitude < 1 then
		knockVelocity = Vector3.zero
	end
end

local function onRender(dt: number)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:Move(readMoveVector(), false)
	end
	if character and knockVelocity.Magnitude > 0 then
		applyKnockback(character, dt)
	end

	-- Hold left click: stream the cursor point to the server.
	if mouseDownAt and os.clock() - mouseDownAt >= ARMY.HoldThreshold and hasLiveCharacter() then
		holding = true
		local point = mouseGroundPoint()
		if point then
			showMarker(point)
			local now = os.clock()
			if now - lastCursorSend >= 1 / ARMY.CursorSendRate then
				lastCursorSend = now
				sendCommand("cursor", point)
			end
		end
	end
end

local function createMarker()
	marker = Instance.new("Part")
	marker.Name = "ArmyMarker"
	marker.Shape = Enum.PartType.Cylinder
	marker.Size = Vector3.new(0.2, 4, 4)
	marker.Anchored = true
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
	marker.CastShadow = false
	marker.Material = Enum.Material.Neon
	marker.Color = BrickColor.new("Royal purple").Color
	marker.Transparency = 1
	marker.Parent = workspace
end

function InputController.start()
	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	commandEvent = remotes:WaitForChild("Command") :: RemoteEvent
	local knockbackEvent = remotes:WaitForChild("Knockback") :: RemoteEvent
	knockbackEvent.OnClientEvent:Connect(function(vx: any, vz: any)
		if typeof(vx) == "number" and typeof(vz) == "number" then
			knockVelocity += Vector3.new(vx, 0, vz)
		end
	end)
	createMarker()
	task.spawn(disableDefaultControls)

	ContextActionService:BindAction("NecroRecall", onRecall, false, Enum.KeyCode.Space, Enum.KeyCode.R)
	UserInputService.InputBegan:Connect(onInputBegan)
	UserInputService.InputEnded:Connect(onInputEnded)

	-- The army reverts to following on death; clear the marker to match.
	player.CharacterAdded:Connect(function()
		showMarker(nil)
	end)

	RunService:BindToRenderStep("NecroInput", Enum.RenderPriority.Input.Value + 1, onRender)
end

return InputController
