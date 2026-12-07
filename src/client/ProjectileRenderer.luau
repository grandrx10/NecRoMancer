--!strict
-- Draws arrows (plain, flame, ice), fireballs, ice bolts, catapult boulders
-- and brute slams from the server's shot events. Purely visual:
-- the server has already decided whether each shot hits.
-- Shots are delayed by RenderDelay so they line up with the units, which are
-- also drawn that far behind the server.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Shots = require(ReplicatedStorage.Shared.Shots)
local UnitRenderer = require(script.Parent.UnitRenderer)

local PROJ = Config.Projectiles
local SLAM = Config.Units.Brute.SplashRadius
local SLAM_COLOR = Color3.fromRGB(150, 120, 90)
local PARK = CFrame.new(0, -1000, 0)
local K = Shots.Kind

-- How each shot kind looks. `burst`: splash shown where it lands.
type Look = {
	size: Vector3,
	ball: boolean,
	neon: boolean,
	color: Color3,
	arc: number, -- times Config.Projectiles.ArcHeight
	burst: { radius: number, color: Color3, neon: boolean }?,
}

local LOOKS: { [number]: Look } = {
	[K.Arrow] = { size = Vector3.new(0.12, 0.12, 1.6), ball = false, neon = false, color = BrickColor.new("Brown").Color, arc = 1 },
	[K.FlameArrow] = { size = Vector3.new(0.18, 0.18, 1.6), ball = false, neon = true, color = Color3.fromRGB(255, 120, 30), arc = 1 },
	[K.IceArrow] = { size = Vector3.new(0.18, 0.18, 1.6), ball = false, neon = true, color = Color3.fromRGB(140, 220, 255), arc = 1 },
	[K.Fireball] = {
		size = Vector3.new(1.3, 1.3, 1.3),
		ball = true,
		neon = true,
		color = Color3.fromRGB(255, 120, 30),
		arc = 2,
		burst = { radius = Config.Units.Wizard.SplashRadius, color = Color3.fromRGB(255, 140, 40), neon = true },
	},
	[K.IceBolt] = {
		size = Vector3.new(1.3, 1.3, 1.3),
		ball = true,
		neon = true,
		color = Color3.fromRGB(120, 200, 255),
		arc = 2,
		burst = { radius = Config.Units.IceWizard.SplashRadius, color = Color3.fromRGB(170, 225, 255), neon = true },
	},
	[K.Boulder] = {
		size = Vector3.new(1.6, 1.6, 1.6),
		ball = true,
		neon = false,
		color = BrickColor.new("Dark stone grey").Color,
		arc = 5,
		burst = { radius = Config.Units.Catapult.SplashRadius, color = Color3.fromRGB(140, 120, 95), neon = false },
	},
}

type Flight = {
	kind: number,
	part: BasePart,
	from: Vector3,
	to: Vector3,
	start: number,
	duration: number,
	arc: number,
}

type Burst = { part: BasePart, start: number, radius: number, flat: boolean }

local ProjectileRenderer = {}

local folder: Folder
local pools: { [number]: { BasePart } } = {}
for kind in LOOKS do
	pools[kind] = {}
end
local burstPool: { BasePart } = {}
local flights: { Flight } = {}
local bursts: { Burst } = {}

local function makePart(kind: number): BasePart
	local look = LOOKS[kind]
	local p = Instance.new("Part")
	p.Name = "Shot"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	if look.ball then
		p.Shape = Enum.PartType.Ball
	end
	p.Size = look.size
	p.Material = if look.neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
	p.Color = look.color
	p.CFrame = PARK
	p.Parent = folder
	return p
end

local function takeBurst(): BasePart
	local p = table.remove(burstPool)
	if p then
		return p
	end
	local b = Instance.new("Part")
	b.Name = "Burst"
	b.Shape = Enum.PartType.Ball
	b.Anchored = true
	b.CanCollide = false
	b.CanQuery = false
	b.CanTouch = false
	b.CastShadow = false
	b.Material = Enum.Material.Neon
	b.Color = Color3.fromRGB(255, 140, 40)
	b.Parent = folder
	return b
end

local function onShots(b: any)
	if typeof(b) ~= "buffer" then
		return
	end
	local startAt = os.clock() + Config.Sim.RenderDelay
	Shots.unpack(b, function(shooterId, kind, fromX, fromZ, toX, toZ, flight)
		if kind == Shots.Kind.Slam then
			-- A dust ring on the ground around the brute.
			local burst = takeBurst()
			burst.Shape = Enum.PartType.Cylinder
			burst.Color = SLAM_COLOR
			burst.Material = Enum.Material.SmoothPlastic
			burst.Transparency = 0.3
			burst.Size = Vector3.new(0.3, 1, 1)
			burst.CFrame = CFrame.new(fromX, 0.2, fromZ) * CFrame.Angles(0, 0, math.pi / 2)
			table.insert(bursts, { part = burst, start = startAt, radius = SLAM, flat = true })
			return
		end
		local pool = pools[kind]
		if not pool then
			return
		end
		UnitRenderer.faceToward(shooterId, toX, toZ)
		local height = UnitRenderer.shotHeight(shooterId)
		table.insert(flights, {
			kind = kind,
			part = table.remove(pool) or makePart(kind),
			from = Vector3.new(fromX, height, fromZ),
			to = Vector3.new(toX, 0.8, toZ),
			start = startAt,
			duration = math.max(flight, 0.05),
			arc = PROJ.ArcHeight * LOOKS[kind].arc,
		})
	end)
end

local parts: { BasePart } = {}
local cframes: { CFrame } = {}

local function onRender()
	local now = os.clock()
	table.clear(parts)
	table.clear(cframes)

	for i = #flights, 1, -1 do
		local f = flights[i]
		local t = (now - f.start) / f.duration
		if t < 0 then
			continue -- not launched yet
		end
		if t >= 1 then
			table.insert(parts, f.part)
			table.insert(cframes, PARK)
			table.insert(pools[f.kind], f.part)
			flights[i] = flights[#flights]
			flights[#flights] = nil
			local splash = LOOKS[f.kind].burst
			if splash then
				local burst = takeBurst()
				burst.Shape = Enum.PartType.Ball
				burst.Color = splash.color
				burst.Material = if splash.neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
				burst.Transparency = 0.2
				burst.Size = Vector3.one
				burst.CFrame = CFrame.new(f.to)
				table.insert(bursts, { part = burst, start = now, radius = splash.radius, flat = false })
			end
			continue
		end
		local pos = f.from:Lerp(f.to, t) + Vector3.new(0, f.arc * 4 * t * (1 - t), 0)
		-- Point along the direction of travel.
		local ahead = math.min(t + 0.02, 1)
		local nextPos = f.from:Lerp(f.to, ahead) + Vector3.new(0, f.arc * 4 * ahead * (1 - ahead), 0)
		local cf = if (nextPos - pos).Magnitude > 1e-3 then CFrame.lookAt(pos, nextPos) else CFrame.new(pos)
		table.insert(parts, f.part)
		table.insert(cframes, cf)
	end

	if #parts > 0 then
		workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
	end

	-- Fireball bursts: grow to the splash radius and fade.
	for i = #bursts, 1, -1 do
		local burst = bursts[i]
		local t = (now - burst.start) / 0.35
		if t < 0 then
			continue -- waiting out RenderDelay
		elseif t >= 1 then
			burst.part.CFrame = PARK
			table.insert(burstPool, burst.part)
			bursts[i] = bursts[#bursts]
			bursts[#bursts] = nil
		else
			local d = burst.radius * 2 * (0.3 + 0.7 * t)
			burst.part.Size = if burst.flat then Vector3.new(0.3, d, d) else Vector3.one * d
			burst.part.Transparency = 0.2 + 0.8 * t
		end
	end
end

function ProjectileRenderer.start()
	folder = Instance.new("Folder")
	folder.Name = "Projectiles"
	folder.Parent = workspace
	local shotsEvent = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Shots") :: UnreliableRemoteEvent
	shotsEvent.OnClientEvent:Connect(onShots)
	RunService.RenderStepped:Connect(onRender)
end

return ProjectileRenderer
