--!strict
-- Little 3D portraits of units for the HUD and unlock tree: a ViewportFrame
-- holding the same blocky model UnitRenderer draws in the world.

local RunService = game:GetService("RunService")

local UnitRenderer = require(script.Parent.Parent.UnitRenderer)

local UnitPreview = {}

type Spinner = { model: Model, pivot: CFrame, frame: ViewportFrame }

local spinners: { Spinner } = {}
local spinning = false

-- Creates a ViewportFrame showing `unitName` (a Config.Units key). With
-- `spin`, the model turns slowly while the frame is visible.
function UnitPreview.create(unitName: string, parent: Instance, spin: boolean?): ViewportFrame
	local frame = Instance.new("ViewportFrame")
	frame.Name = unitName .. "Preview"
	frame.BackgroundTransparency = 1
	frame.Ambient = Color3.fromRGB(150, 150, 165)
	frame.LightColor = Color3.fromRGB(255, 245, 230)
	frame.LightDirection = Vector3.new(-0.6, -1, -0.8)

	local model = UnitRenderer.buildPreview(unitName)
	model.Parent = frame

	-- Frame the model from the front-right, slightly above.
	local box, size = model:GetBoundingBox()
	local center = box.Position
	local radius = size.Magnitude / 2
	local camera = Instance.new("Camera")
	camera.FieldOfView = 30
	local distance = radius / math.tan(math.rad(camera.FieldOfView / 2)) * 1.05
	local dir = Vector3.new(0.55, 0.35, -1).Unit
	camera.CFrame = CFrame.lookAt(center + dir * distance, center)
	camera.Parent = frame
	frame.CurrentCamera = camera
	frame.Parent = parent

	if spin then
		table.insert(spinners, { model = model, pivot = CFrame.new(center.X, 0, center.Z), frame = frame })
		if not spinning then
			spinning = true
			local angle = 0
			RunService.RenderStepped:Connect(function(dt)
				angle += dt * 0.8
				local turn = CFrame.Angles(0, math.sin(angle) * 0.6, 0)
				for i = #spinners, 1, -1 do
					local s = spinners[i]
					if not s.frame.Parent then
						table.remove(spinners, i)
					elseif s.frame.Visible and s.frame:FindFirstAncestorWhichIsA("LayerCollector") then
						s.model:PivotTo(s.pivot * turn)
					end
				end
			end)
		end
		model.WorldPivot = CFrame.new(center.X, 0, center.Z)
	end
	return frame
end

return UnitPreview
