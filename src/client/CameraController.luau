--!strict
-- Fixed overhead camera: tilted down by Config.Camera.Pitch, always facing
-- north (-Z), smooth follow, scroll-wheel zoom.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.Shared.Config)

local CAM = Config.Camera
local PITCH = math.rad(CAM.Pitch)
-- Unit offset from the focus point to the camera: up and to the south (+Z).
local OFFSET_DIR = Vector3.new(0, math.sin(PITCH), math.cos(PITCH))

local player = Players.LocalPlayer

local CameraController = {}

local targetDistance = CAM.DefaultDistance
local distance = CAM.DefaultDistance
local focus: Vector3? = nil

local function getRoot(): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function onRender(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable

	local root = getRoot()
	if root then
		local goal = root.Position
		if focus == nil or (goal - focus).Magnitude > 200 then
			focus = goal -- snap on spawn / teleport
		else
			local alpha = 1 - math.exp(-CAM.FollowSharpness * dt)
			focus = focus:Lerp(goal, alpha)
		end
	end

	distance += (targetDistance - distance) * (1 - math.exp(-CAM.ZoomSharpness * dt))

	if focus then
		local eye = focus + OFFSET_DIR * distance
		camera.CFrame = CFrame.lookAt(eye, focus)
	end
end

local function onInputChanged(input: InputObject, _processed: boolean)
	if input.UserInputType == Enum.UserInputType.MouseWheel then
		targetDistance = math.clamp(targetDistance - input.Position.Z * CAM.ZoomStep, CAM.MinDistance, CAM.MaxDistance)
	end
end

function CameraController.getFocus(): Vector3?
	return focus
end

function CameraController.start()
	RunService:BindToRenderStep("NecroCamera", Enum.RenderPriority.Camera.Value + 1, onRender)
	UserInputService.InputChanged:Connect(onInputChanged)
end

return CameraController
