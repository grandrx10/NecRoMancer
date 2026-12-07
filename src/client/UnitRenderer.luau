--!strict
-- Draws server units from snapshots. Keeps a pool of blocky bodies per unit
-- kind, interpolates each unit RenderDelay behind the server, animates a
-- rigid walk and per-kind poses, and moves every part in one
-- workspace:BulkMoveTo call per frame.
--
-- Also builds still preview models of each unit for the HUD and unlock tree
-- (UnitRenderer.buildPreview), using exactly the same bodies and poses.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)

local SIM = Config.Sim
local WALK = Config.Walk
local Kind = Snapshot.Kind
local State = Snapshot.State

-- Rigs: half-size R6 proportions, optionally scaled (Brutes are bigger) ------

type Rig = {
	scale: number,
	leg: Vector3,
	torso: Vector3,
	arm: Vector3,
	head: Vector3,
	torsoOffset: CFrame,
	headOffset: CFrame,
	lArmPivot: CFrame,
	rArmPivot: CFrame,
	armHang: CFrame,
	lLegPivot: CFrame,
	rLegPivot: CFrame,
	legHang: CFrame,
	shoulderY: number,
	height: number,
}

local function makeRig(scale: number): Rig
	local leg = Vector3.new(0.5, 1, 0.5) * scale
	local torso = Vector3.new(1, 1, 0.5) * scale
	local arm = Vector3.new(0.5, 1, 0.5) * scale
	local head = Vector3.new(0.6, 0.6, 0.6) * scale
	local hipY = leg.Y
	local shoulderY = leg.Y + torso.Y
	return {
		scale = scale,
		leg = leg,
		torso = torso,
		arm = arm,
		head = head,
		torsoOffset = CFrame.new(0, hipY + torso.Y / 2, 0),
		headOffset = CFrame.new(0, shoulderY + head.Y / 2, 0),
		lArmPivot = CFrame.new(-(torso.X + arm.X) / 2, shoulderY - arm.X / 2, 0),
		rArmPivot = CFrame.new((torso.X + arm.X) / 2, shoulderY - arm.X / 2, 0),
		armHang = CFrame.new(0, -(arm.Y / 2 - arm.X / 2), 0),
		lLegPivot = CFrame.new(-leg.X / 2, hipY, 0),
		rLegPivot = CFrame.new(leg.X / 2, hipY, 0),
		legHang = CFrame.new(0, -leg.Y / 2, 0),
		shoulderY = shoulderY,
		height = leg.Y + torso.Y + head.Y,
	}
end

local NORMAL = makeRig(1)
local BIG = makeRig(1.7)

local TOWER_RADIUS = Config.Units.Tower.Radius
local TOWER_HEIGHT = 8
-- The pillar stops just under the crown so their tops never z-fight.
local PILLAR = Vector3.new(TOWER_RADIUS * 2, TOWER_HEIGHT - 0.3, TOWER_RADIUS * 2)

local PARK = CFrame.new(0, -1000, 0)
local ZOMBIE_ARMS = math.rad(80) -- arms held out in front
local BOW_ARM = math.rad(90)
local TWO_PI = 2 * math.pi
local MAX_SAMPLES = 5
local RISE_TIME = Config.Army.SummonRiseTime
local FALL_TIME = 0.25
local FLASH_TIME = 0.12
local FACE_TIME = 1.2 -- how long a unit keeps facing where it last shot
local FLASH_COLOR = Color3.new(1, 1, 1)

-- Looks ------------------------------------------------------------------------

type Pose = "zombie" | "bow" | "caster" | "sword" | "plain"
-- "base" is the ground point without the unit's facing: it never turns (tower stonework).
type Attach = "base" | "ground" | "torso" | "head" | "larm" | "rarm"

-- Extras that move: horse legs swing with the walk (in two diagonal pairs),
-- a catapult arm throws when it shoots. `offset` is then the pivot and
-- `hang` places the part from it.
type Swing = "legA" | "legB" | "throw"

-- An extra block attached to the body (hat, quiver, bow, sword, pillar...).
-- `team`: coloured purple / red like the torso.
type Extra = {
	name: string,
	size: Vector3,
	attach: Attach,
	offset: CFrame,
	color: Color3,
	collide: boolean?,
	swing: Swing?,
	hang: CFrame?,
	team: boolean?,
}

type Style = {
	rig: Rig,
	skin: Color3,
	legs: Color3,
	torso: Color3?, -- nil = purple for your own units, red for enemies
	pose: Pose,
	lift: number, -- body stands this high (towers stand on a pillar)
	extras: { Extra },
}

local FRIENDLY_TORSO = BrickColor.new("Royal purple").Color
local ENEMY_TORSO = BrickColor.new("Crimson").Color
local ZOMBIE_SKIN = BrickColor.new("Bright green").Color
local HUMAN_SKIN = Color3.fromRGB(234, 184, 146)
local WOOD = BrickColor.new("Brown").Color
local STEEL = BrickColor.new("Light stone grey").Color
local GOLD = BrickColor.new("Bright yellow").Color
local IRON = BrickColor.new("Dark stone grey").Color
local VISOR = Color3.fromRGB(25, 25, 30)
local ZOMBIE_HORSE = Color3.fromRGB(88, 98, 78)
local HUMAN_HORSE = Color3.fromRGB(122, 82, 52)
local FLAME = Color3.fromRGB(255, 110, 30)
local ICE = Color3.fromRGB(140, 210, 255)
local ICE_DEEP = Color3.fromRGB(70, 150, 230)

local BOW: Extra = { name = "Bow", size = Vector3.new(0.12, 1.4, 0.12), attach = "larm", offset = CFrame.new(0, -0.45, -0.2), color = WOOD }
local QUIVER: Extra = {
	name = "Quiver",
	size = Vector3.new(0.3, 0.8, 0.3),
	attach = "torso",
	offset = CFrame.new(0.2, 0.15, 0.25 + 0.15) * CFrame.Angles(0, 0, 0.35),
	color = BrickColor.new("Reddish brown").Color,
}
-- Sword held in the right hand, blade along the arm's forward axis.
local BLADE: Extra = { name = "Blade", size = Vector3.new(0.1, 0.22, 1.5), attach = "rarm", offset = CFrame.new(0, -0.42, -0.85), color = STEEL }
local GUARD: Extra = { name = "Guard", size = Vector3.new(0.45, 0.12, 0.12), attach = "rarm", offset = CFrame.new(0, -0.42, -0.12), color = GOLD }

-- Knight armour: closed helm with a visor slit, pauldrons and a shield.
local function knightGear(helm: Color3, shield: Color3?, plume: Color3?): { Extra }
	local gear: { Extra } = {
		{ name = "Helm", size = Vector3.new(0.72, 0.72, 0.72), attach = "head", offset = CFrame.new(0, 0.04, 0), color = helm },
		{ name = "Visor", size = Vector3.new(0.5, 0.1, 0.05), attach = "head", offset = CFrame.new(0, 0.08, -0.37), color = VISOR },
		{ name = "Pauldron", size = Vector3.new(0.62, 0.25, 0.62), attach = "larm", offset = CFrame.new(0, 0.3, 0), color = helm },
		{ name = "Pauldron", size = Vector3.new(0.62, 0.25, 0.62), attach = "rarm", offset = CFrame.new(0, 0.3, 0), color = helm },
		{ name = "Shield", size = Vector3.new(0.12, 1.05, 0.85), attach = "larm", offset = CFrame.new(-0.33, -0.3, -0.1), color = shield or helm, team = shield == nil },
		{ name = "Boss", size = Vector3.new(0.08, 0.3, 0.3), attach = "larm", offset = CFrame.new(-0.42, -0.3, -0.1), color = GOLD },
		BLADE,
		GUARD,
	}
	if plume then
		table.insert(gear, { name = "Plume", size = Vector3.new(0.12, 0.35, 0.55), attach = "head", offset = CFrame.new(0, 0.55, 0.05), color = plume })
	end
	return gear
end

-- A horse under the rider (the rider stands on it: Style.lift = HORSE_LIFT).
local HORSE_LIFT = 1.6
local function horse(color: Color3, extras: { Extra }): { Extra }
	local dark = color:Lerp(Color3.new(), 0.35)
	local list: { Extra } = {
		{ name = "HorseBody", size = Vector3.new(1.4, 1.2, 3), attach = "ground", offset = CFrame.new(0, HORSE_LIFT + 0.35, 0.2), color = color },
		{ name = "Saddle", size = Vector3.new(1.5, 0.2, 1.1), attach = "ground", offset = CFrame.new(0, HORSE_LIFT + 1.0, 0.25), color = color, team = true },
		{
			name = "HorseNeck",
			size = Vector3.new(0.65, 1.3, 0.75),
			attach = "ground",
			offset = CFrame.new(0, HORSE_LIFT + 1.0, -1.25) * CFrame.Angles(math.rad(-30), 0, 0),
			color = color,
		},
		{ name = "HorseHead", size = Vector3.new(0.6, 0.6, 1.25), attach = "ground", offset = CFrame.new(0, HORSE_LIFT + 1.55, -1.85), color = color },
		{ name = "Mane", size = Vector3.new(0.2, 1.1, 0.4), attach = "ground", offset = CFrame.new(0, HORSE_LIFT + 1.2, -1.05) * CFrame.Angles(math.rad(-30), 0, 0), color = dark },
		{ name = "Tail", size = Vector3.new(0.22, 1, 0.25), attach = "ground", offset = CFrame.new(0, HORSE_LIFT + 0.25, 1.85) * CFrame.Angles(math.rad(-25), 0, 0), color = dark },
	}
	-- Legs swing in diagonal pairs from the hips.
	local legs: { { x: number, z: number, swing: Swing } } = {
		{ x = 0.45, z = -0.95, swing = "legA" },
		{ x = -0.45, z = -0.95, swing = "legB" },
		{ x = 0.45, z = 1.25, swing = "legB" },
		{ x = -0.45, z = 1.25, swing = "legA" },
	}
	for _, leg in legs do
		table.insert(list, {
			name = "HorseLeg",
			size = Vector3.new(0.35, HORSE_LIFT, 0.35),
			attach = "ground",
			offset = CFrame.new(leg.x, HORSE_LIFT, leg.z),
			hang = CFrame.new(0, -HORSE_LIFT / 2, 0),
			swing = leg.swing,
			color = dark,
		})
	end
	for _, e in extras do
		table.insert(list, e)
	end
	return list
end

-- A catapult beside its zombie (to the zombie's right), throwing forward.
local function catapult(): { Extra }
	local wood = BrickColor.new("Reddish brown").Color
	local cx = 2
	local list: { Extra } = {
		{ name = "Frame", size = Vector3.new(1.6, 0.4, 3), attach = "ground", offset = CFrame.new(cx, 0.7, 0.2), color = wood },
		{ name = "Post", size = Vector3.new(0.25, 1.6, 0.25), attach = "ground", offset = CFrame.new(cx - 0.55, 1.6, -0.3), color = wood },
		{ name = "Post", size = Vector3.new(0.25, 1.6, 0.25), attach = "ground", offset = CFrame.new(cx + 0.55, 1.6, -0.3), color = wood },
		{ name = "Stop", size = Vector3.new(1.35, 0.25, 0.25), attach = "ground", offset = CFrame.new(cx, 2.3, -0.3), color = wood },
		-- The throwing arm pivots on an axle between the posts. At rest it lies
		-- back along the frame; it flings up and forward to throw.
		{
			name = "Arm",
			size = Vector3.new(0.25, 0.25, 2.4),
			attach = "ground",
			offset = CFrame.new(cx, 1.2, -0.3),
			hang = CFrame.new(0, 0, -1.1),
			swing = "throw",
			color = wood:Lerp(Color3.new(1, 1, 1), 0.1),
		},
		{
			name = "Bucket",
			size = Vector3.new(0.75, 0.35, 0.75),
			attach = "ground",
			offset = CFrame.new(cx, 1.2, -0.3),
			hang = CFrame.new(0, 0, -2.25),
			swing = "throw",
			color = IRON,
		},
	}
	for _, w in { { -0.95, -0.8 }, { 0.95, -0.8 }, { -0.95, 1.2 }, { 0.95, 1.2 } } do
		table.insert(list, { name = "Wheel", size = Vector3.new(0.25, 1, 1), attach = "ground", offset = CFrame.new(cx + w[1], 0.5, w[2]), color = IRON })
	end
	return list
end

local function hood(color: Color3): Extra
	return { name = "Hood", size = Vector3.new(0.7, 0.4, 0.7), attach = "head", offset = CFrame.new(0, 0.18, 0.04), color = color }
end

local function wizardHat(color: Color3): { Extra }
	return {
		{ name = "HatBrim", size = Vector3.new(0.85, 0.12, 0.85), attach = "head", offset = CFrame.new(0, 0.3 + 0.06, 0), color = color },
		{ name = "HatTop", size = Vector3.new(0.45, 0.55, 0.45), attach = "head", offset = CFrame.new(0, 0.3 + 0.38, 0), color = color },
	}
end

local STYLES: { [number]: Style } = {
	[Kind.Villager] = {
		rig = NORMAL,
		skin = HUMAN_SKIN,
		legs = BrickColor.new("Reddish brown").Color,
		torso = BrickColor.new("Brick yellow").Color,
		pose = "plain",
		lift = 0,
		extras = {},
	},
	[Kind.Zombie] = { rig = NORMAL, skin = ZOMBIE_SKIN, legs = BrickColor.new("Dark stone grey").Color, pose = "zombie", lift = 0, extras = {} },
	[Kind.Sword] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = BrickColor.new("Dark stone grey").Color,
		pose = "sword",
		lift = 0,
		extras = { BLADE, GUARD },
	},
	[Kind.Brute] = {
		rig = BIG,
		skin = BrickColor.new("Earth green").Color,
		legs = BrickColor.new("Black").Color,
		pose = "zombie",
		lift = 0,
		extras = {
			{ name = "LeftPad", size = Vector3.new(0.6, 0.3, 0.6) * BIG.scale, attach = "larm", offset = CFrame.new(0, 0.35 * BIG.scale, 0), color = BrickColor.new("Dark stone grey").Color },
		},
	},
	[Kind.Archer] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = BrickColor.new("Earth green").Color,
		pose = "bow",
		lift = 0,
		extras = { BOW, QUIVER },
	},
	[Kind.Wizard] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = BrickColor.new("Navy blue").Color,
		pose = "caster",
		lift = 0,
		extras = wizardHat(BrickColor.new("Navy blue").Color),
	},
	[Kind.IceWizard] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = ICE_DEEP,
		pose = "caster",
		lift = 0,
		extras = wizardHat(ICE),
	},
	[Kind.FlameArcher] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = BrickColor.new("Maroon").Color,
		pose = "bow",
		lift = 0,
		extras = { BOW, QUIVER, hood(FLAME) },
	},
	[Kind.IceArcher] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = ICE_DEEP,
		pose = "bow",
		lift = 0,
		extras = { BOW, QUIVER, hood(ICE) },
	},
	[Kind.Knight] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = IRON,
		pose = "sword",
		lift = 0,
		extras = knightGear(STEEL:Lerp(Color3.new(0, 0.3, 0), 0.15)),
	},
	[Kind.Rider] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = IRON,
		pose = "sword",
		lift = HORSE_LIFT,
		extras = horse(ZOMBIE_HORSE, knightGear(STEEL:Lerp(Color3.new(0, 0.3, 0), 0.15))),
	},
	[Kind.Catapult] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = BrickColor.new("Dark stone grey").Color,
		pose = "zombie",
		lift = 0,
		extras = catapult(),
	},
	[Kind.HumanKnight] = {
		rig = NORMAL,
		skin = HUMAN_SKIN,
		legs = IRON,
		torso = STEEL,
		pose = "sword",
		lift = 0,
		extras = knightGear(STEEL, Color3.fromRGB(170, 30, 30), BrickColor.new("Bright red").Color),
	},
	[Kind.HumanRider] = {
		rig = NORMAL,
		skin = HUMAN_SKIN,
		legs = IRON,
		torso = STEEL,
		pose = "sword",
		lift = HORSE_LIFT,
		extras = horse(HUMAN_HORSE, knightGear(STEEL, Color3.fromRGB(170, 30, 30), BrickColor.new("Bright yellow").Color)),
	},
	[Kind.Tower] = {
		rig = NORMAL,
		skin = ZOMBIE_SKIN,
		legs = BrickColor.new("Dark stone grey").Color,
		pose = "bow",
		lift = TOWER_HEIGHT,
		extras = {
			{ name = "Pillar", size = PILLAR, attach = "base", offset = CFrame.new(0, PILLAR.Y / 2, 0), color = BrickColor.new("Dark stone grey").Color, collide = true },
			{ name = "Crown", size = Vector3.new(PILLAR.X + 0.8, 0.6, PILLAR.Z + 0.8), attach = "base", offset = CFrame.new(0, TOWER_HEIGHT - 0.3, 0), color = BrickColor.new("Medium stone grey").Color, collide = true },
			{ name = "Merlon", size = Vector3.new(0.6, 0.7, 0.6), attach = "base", offset = CFrame.new(1.55, TOWER_HEIGHT + 0.35, 1.55), color = BrickColor.new("Medium stone grey").Color },
			{ name = "Merlon", size = Vector3.new(0.6, 0.7, 0.6), attach = "base", offset = CFrame.new(-1.55, TOWER_HEIGHT + 0.35, 1.55), color = BrickColor.new("Medium stone grey").Color },
			{ name = "Merlon", size = Vector3.new(0.6, 0.7, 0.6), attach = "base", offset = CFrame.new(1.55, TOWER_HEIGHT + 0.35, -1.55), color = BrickColor.new("Medium stone grey").Color },
			{ name = "Merlon", size = Vector3.new(0.6, 0.7, 0.6), attach = "base", offset = CFrame.new(-1.55, TOWER_HEIGHT + 0.35, -1.55), color = BrickColor.new("Medium stone grey").Color },
			BOW,
			QUIVER,
		},
	},
	[Kind.Soldier] = {
		rig = NORMAL,
		skin = HUMAN_SKIN,
		legs = BrickColor.new("Dark stone grey").Color,
		torso = BrickColor.new("Medium stone grey").Color, -- armour
		pose = "sword",
		lift = 0,
		extras = {
			{ name = "Helmet", size = Vector3.new(0.7, 0.28, 0.7), attach = "head", offset = CFrame.new(0, 0.3, 0), color = STEEL },
			{ name = "Plume", size = Vector3.new(0.12, 0.3, 0.5), attach = "head", offset = CFrame.new(0, 0.55, 0.05), color = BrickColor.new("Bright red").Color },
			BLADE,
			GUARD,
		},
	},
}

type Body = {
	kind: number,
	parts: { BasePart }, -- torso, head, left arm, right arm, left leg, right leg, then extras
	park: { CFrame },
}

export type Entry = {
	id: number,
	kind: number,
	friendly: boolean,
	state: number,
	hp: number,
	body: Body,
	times: { number },
	xs: { number },
	zs: { number },
	lastSeen: number,
	yaw: number,
	phase: number,
	swing: number,
	x: number, -- where it is drawn this frame
	z: number,
	riseStart: number, -- os.clock() when the rise began, 0 if none
	deadStart: number, -- os.clock() when death was seen, 0 while alive
	flashUntil: number, -- hit flash end time, 0 when not flashing
	faceUntil: number, -- keep the yaw set by faceToward until then
	shotAt: number, -- os.clock() of its last shot (catapult arm)
	status: number, -- Snapshot.Status bits (burning / slowed tint)
}

local UnitRenderer = {}

local folder: Folder
local pools: { [number]: { Body } } = {}
local entries: { [number]: Entry } = {}

local latestServerTime = 0
local latestArrival = 0
local renderClock = 0

local stats = { drawn = 0, kbps = 0 }
local bytesThisWindow = 0
local windowStart = os.clock()

-- Bodies ---------------------------------------------------------------------

local function newPart(name: string, size: Vector3, parent: Instance, shadow: boolean, collide: boolean?): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Anchored = true
	part.CanCollide = collide == true
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = shadow
	part.Material = Enum.Material.SmoothPlastic
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CFrame = PARK
	part.Parent = parent
	return part
end

local function styleOf(kind: number): Style
	return STYLES[kind] or STYLES[Kind.Zombie]
end

local function makeParts(kind: number, parent: Instance): { BasePart }
	local style = styleOf(kind)
	local rig = style.rig
	local parts = {
		newPart("Torso", rig.torso, parent, true),
		newPart("Head", rig.head, parent, true),
		newPart("LeftArm", rig.arm, parent, false),
		newPart("RightArm", rig.arm, parent, false),
		newPart("LeftLeg", rig.leg, parent, false),
		newPart("RightLeg", rig.leg, parent, false),
	}
	for _, extra in style.extras do
		table.insert(parts, newPart(extra.name, extra.size, parent, extra.collide == true, extra.collide))
	end
	return parts
end

local function createBody(kind: number): Body
	local model = Instance.new("Model")
	model.Name = "Unit"
	local parts = makeParts(kind, model)
	model.Parent = folder
	return { kind = kind, parts = parts, park = table.create(#parts, PARK) }
end

local BURN_TINT = Color3.fromRGB(255, 120, 30)
local SLOW_TINT = Color3.fromRGB(150, 215, 255)

-- status: Snapshot.Status bits; burning units glow orange, slowed ones icy blue.
local function colorParts(parts: { BasePart }, kind: number, friendly: boolean, status: number?)
	local style = styleOf(kind)
	local team = if friendly then FRIENDLY_TORSO else ENEMY_TORSO
	local tint: Color3? = nil
	local amount = 0
	if status and bit32.band(status, Snapshot.Status.Burning) ~= 0 then
		tint, amount = BURN_TINT, 0.45
	elseif status and bit32.band(status, Snapshot.Status.Slowed) ~= 0 then
		tint, amount = SLOW_TINT, 0.55
	end
	local function paint(part: BasePart, color: Color3)
		part.Color = if tint then color:Lerp(tint, amount) else color
	end
	paint(parts[1], style.torso or team)
	paint(parts[2], style.skin)
	paint(parts[3], style.skin)
	paint(parts[4], style.skin)
	paint(parts[5], style.legs)
	paint(parts[6], style.legs)
	for i, extra in style.extras do
		paint(parts[6 + i], if extra.team then team else extra.color)
	end
end

-- Pose -------------------------------------------------------------------------

-- Arm angles (positive = forward) for a pose and state.
local function armAngles(pose: Pose, state: number, s: number, now: number, phase: number): (number, number)
	if pose == "zombie" then
		if state == State.Attack then
			-- Raise both arms and slam down.
			local a = ZOMBIE_ARMS + 0.4 + math.sin(now * TWO_PI + phase) * 0.7
			return a, a
		end
		return ZOMBIE_ARMS + s * 0.15, ZOMBIE_ARMS - s * 0.15
	elseif pose == "sword" then
		if state == State.Attack then
			-- Overhead chop, once per second.
			local t = (now + phase) % 1
			local swing = if t < 0.3 then math.rad(160) - t / 0.3 * math.rad(140) else math.rad(20) + (t - 0.3) / 0.7 * math.rad(140)
			return math.rad(30), swing
		end
		return s * WALK.ArmSwing, math.rad(50)
	elseif pose == "bow" then
		if state == State.Attack then
			-- Bow arm steady, drawing arm pulls back and releases.
			local draw = (now + phase) % 1
			return BOW_ARM, BOW_ARM - draw * 0.9
		end
		return BOW_ARM * 0.6 + s * 0.1, -s * WALK.ArmSwing
	elseif pose == "caster" then
		if state == State.Charge then
			-- Arms raised high, trembling while the fireball charges.
			local shake = math.sin(now * 40) * 0.08
			return math.rad(165) + shake, math.rad(165) - shake
		elseif state == State.Attack then
			return math.rad(100), math.rad(100)
		end
	end
	local a = s * WALK.ArmSwing
	return a, -a
end

-- CFrames for every part of a body, in part order, written into `out` from
-- index `m + 1`. Returns the new count.
local function poseInto(
	style: Style,
	ground: CFrame,
	base: CFrame,
	armL: number,
	armR: number,
	leg: number,
	throw: number,
	out: { CFrame },
	m: number
): number
	local rig = style.rig
	local root = if style.lift > 0 then ground * CFrame.new(0, style.lift, 0) else ground
	local torso = root * rig.torsoOffset
	local head = root * rig.headOffset
	local lArm = root * rig.lArmPivot * CFrame.Angles(armL, 0, 0) * rig.armHang
	local rArm = root * rig.rArmPivot * CFrame.Angles(armR, 0, 0) * rig.armHang
	out[m + 1] = torso
	out[m + 2] = head
	out[m + 3] = lArm
	out[m + 4] = rArm
	out[m + 5] = root * rig.lLegPivot * CFrame.Angles(-leg, 0, 0) * rig.legHang
	out[m + 6] = root * rig.rLegPivot * CFrame.Angles(leg, 0, 0) * rig.legHang
	m += 6
	for _, extra in style.extras do
		local at = if extra.attach == "base"
			then base
			elseif extra.attach == "ground" then ground
			elseif extra.attach == "torso" then torso
			elseif extra.attach == "head" then head
			elseif extra.attach == "larm" then lArm
			else rArm
		m += 1
		local swing = extra.swing
		if swing then
			local angle = if swing == "throw" then throw elseif swing == "legA" then leg else -leg
			out[m] = at * extra.offset * CFrame.Angles(angle, 0, 0) * (extra.hang or CFrame.identity)
		else
			out[m] = at * extra.offset
		end
	end
	return m
end

-- Catapult arm angle: lies back at rest, flings up and over when it shoots,
-- then winds back down.
local THROW_REST = math.rad(170)
local THROW_UP = math.rad(70)
local function throwAngle(shotAt: number, now: number): number
	local t = now - shotAt
	if t < 0 or t > 1.3 then
		return THROW_REST
	elseif t < 0.15 then
		return THROW_REST + (THROW_UP - THROW_REST) * (t / 0.15)
	end
	return THROW_UP + (THROW_REST - THROW_UP) * ((t - 0.15) / 1.15)
end

-- Pool -----------------------------------------------------------------------

local function acquire(id: number, kind: number, friendly: boolean): Entry
	local pool = pools[kind]
	local body = (pool and table.remove(pool)) or createBody(kind)
	colorParts(body.parts, kind, friendly)
	local entry: Entry = {
		id = id,
		kind = kind,
		friendly = friendly,
		state = 0,
		hp = 1,
		body = body,
		times = {},
		xs = {},
		zs = {},
		lastSeen = 0,
		yaw = 0,
		phase = math.random() * TWO_PI,
		swing = 0,
		x = 0,
		z = 0,
		riseStart = 0,
		deadStart = 0,
		flashUntil = 0,
		faceUntil = 0,
		shotAt = 0,
		status = 0,
	}
	entries[id] = entry
	return entry
end

local function release(entry: Entry)
	entries[entry.id] = nil
	local body = entry.body
	workspace:BulkMoveTo(body.parts, body.park, Enum.BulkMoveMode.FireCFrameChanged)
	local pool = pools[body.kind]
	if not pool then
		pool = {}
		pools[body.kind] = pool
	end
	table.insert(pool, body)
end

-- Network --------------------------------------------------------------------

local function pushSample(entry: Entry, t: number, x: number, z: number)
	local times = entry.times
	local n = #times
	if n > 0 and t <= times[n] then
		return -- duplicate or out of order
	end
	if n >= MAX_SAMPLES then
		table.remove(times, 1)
		table.remove(entry.xs, 1)
		table.remove(entry.zs, 1)
		n -= 1
	end
	times[n + 1] = t
	entry.xs[n + 1] = x
	entry.zs[n + 1] = z
end

local function onSnapshot(b: any)
	if typeof(b) ~= "buffer" then
		return
	end
	local serverTime, count = Snapshot.header(b)
	if not serverTime then
		return
	end
	bytesThisWindow += buffer.len(b)

	local now = os.clock()
	if serverTime > latestServerTime then
		latestServerTime = serverTime
		latestArrival = now
	end

	for i = 0, count - 1 do
		local id, kind, friendly, state, x, z, hp, status = Snapshot.read(b, i)
		local entry = entries[id]
		if entry and (entry.kind ~= kind or entry.friendly ~= friendly) then
			release(entry)
			entry = nil
		end
		local isNew = entry == nil
		local e = entry or acquire(id, kind, friendly)
		pushSample(e, serverTime, x, z)

		if state == State.Rise and isNew then
			e.riseStart = now
		elseif state == State.Dead and e.deadStart == 0 then
			e.deadStart = now
		end
		if not isNew and hp < e.hp - 1e-3 and state ~= State.Dead then
			e.flashUntil = now + FLASH_TIME
			for _, part in e.body.parts do
				part.Color = FLASH_COLOR
			end
		end

		if status ~= e.status then
			e.status = status
			if e.flashUntil == 0 then
				colorParts(e.body.parts, e.kind, e.friendly, status)
			end
		end
		e.state = state
		e.hp = hp
		e.lastSeen = now
	end
end

-- Rendering ------------------------------------------------------------------

-- Position and velocity at time t, interpolated between samples.
local function sampleAt(e: Entry, t: number): (number, number, number, number)
	local times, xs, zs = e.times, e.xs, e.zs
	local n = #times
	if n == 1 or t <= times[1] then
		return xs[1], zs[1], 0, 0
	end
	local i = n - 1
	while i > 1 and times[i] > t do
		i -= 1
	end
	local t0, t1 = times[i], times[i + 1]
	local span = t1 - t0
	local vx = (xs[i + 1] - xs[i]) / span
	local vz = (zs[i + 1] - zs[i]) / span
	if t >= t1 then
		local ahead = math.min(t - t1, SIM.MaxExtrapolate)
		return xs[i + 1] + vx * ahead, zs[i + 1] + vz * ahead, vx, vz
	end
	local a = (t - t0) / span
	return xs[i] + (xs[i + 1] - xs[i]) * a, zs[i] + (zs[i + 1] - zs[i]) * a, vx, vz
end

local moveParts: { BasePart } = {}
local moveCFrames: { CFrame } = {}

local function onRender(dt: number)
	local now = os.clock()

	-- Render clock: follows the newest server time minus RenderDelay, smoothed
	-- so packet jitter doesn't make units stutter.
	if latestServerTime > 0 then
		local target = latestServerTime + (now - latestArrival) - SIM.RenderDelay
		renderClock += dt
		local err = target - renderClock
		if math.abs(err) > 0.25 then
			renderClock = target
		else
			renderClock += err * math.min(1, dt * 5)
		end
	end

	table.clear(moveParts)
	table.clear(moveCFrames)
	local m = 0
	local drawn = 0
	local fullSpeed = Config.Army.MoveSpeed
	local blendAlpha = 1 - math.exp(-WALK.BlendSharpness * dt)
	local turnAlpha = math.min(1, dt * 12)

	for _, e in entries do
		if now - e.lastSeen > SIM.StaleTime then
			release(e)
			continue
		end
		drawn += 1

		local x, z, vx, vz = sampleAt(e, renderClock)
		e.x, e.z = x, z
		local speed = math.sqrt(vx * vx + vz * vz)
		if speed > 0.5 and now > e.faceUntil then
			local want = math.atan2(-vx, -vz)
			local diff = (want - e.yaw + math.pi) % TWO_PI - math.pi
			e.yaw += diff * turnAlpha
		end

		if e.flashUntil > 0 and now >= e.flashUntil then
			e.flashUntil = 0
			colorParts(e.body.parts, e.kind, e.friendly, e.status)
		end

		local style = styleOf(e.kind)
		-- Small units take steps more often than big ones.
		e.swing += (math.clamp(speed / fullSpeed, 0, 1) - e.swing) * blendAlpha
		e.phase = (e.phase + speed * dt * WALK.StepsPerStud * 2 / style.rig.scale) % TWO_PI
		local s = math.sin(e.phase) * e.swing
		local armL, armR = armAngles(style.pose, e.state, s, now, e.phase)

		local ground = CFrame.new(x, 0, z) * CFrame.Angles(0, e.yaw, 0)
		local base = CFrame.new(x, 0, z)
		if e.riseStart > 0 then
			-- Rising out of the ground (hidden below the baseplate at first).
			local t = (now - e.riseStart) / RISE_TIME
			if t >= 1 then
				e.riseStart = 0
			else
				local sink = CFrame.new(0, -(style.rig.height + style.lift) * (1 - t), 0)
				ground = sink * ground
				base = sink * base
			end
		end
		if e.deadStart > 0 then
			-- Topple backwards about the feet.
			local t = math.min((now - e.deadStart) / FALL_TIME, 1)
			ground *= CFrame.Angles(t * math.pi / 2, 0, 0)
			base *= CFrame.Angles(t * math.pi / 2, 0, 0)
		end

		local first = m
		m = poseInto(style, ground, base, armL, armR, s * WALK.LegSwing, throwAngle(e.shotAt, now), moveCFrames, m)
		local p = e.body.parts
		for i = 1, m - first do
			moveParts[first + i] = p[i]
		end
	end

	if m > 0 then
		workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end

	stats.drawn = drawn
	local window = now - windowStart
	if window >= 1 then
		stats.kbps = bytesThisWindow / window / 1024
		bytesThisWindow = 0
		windowStart = now
	end
end

-- Public -------------------------------------------------------------------------

-- Turns a unit to face a world point for a moment (used when it shoots).
function UnitRenderer.faceToward(id: number, x: number, z: number)
	local e = entries[id]
	if not e then
		return
	end
	local dx, dz = x - e.x, z - e.z
	if dx * dx + dz * dz > 1e-4 then
		e.yaw = math.atan2(-dx, -dz)
		e.faceUntil = os.clock() + FACE_TIME
	end
	e.shotAt = os.clock() + Config.Sim.RenderDelay -- the shot is drawn this much later
end

-- Every unit currently drawn, keyed by id. Read-only for callers.
function UnitRenderer.getEntries(): { [number]: Entry }
	return entries
end

-- Height a shot leaves from, for a given shooter.
function UnitRenderer.shotHeight(id: number): number
	local e = entries[id]
	local style = styleOf(if e then e.kind else Kind.Zombie)
	return style.lift + style.rig.shoulderY
end

-- Rough ground radius of a unit kind (for bump detection).
function UnitRenderer.radiusOf(kind: number): number
	if kind == Kind.Tower then
		return TOWER_RADIUS
	elseif kind == Kind.Catapult or kind == Kind.Rider or kind == Kind.HumanRider then
		return 1.2
	end
	return 0.5 * styleOf(kind).rig.scale
end

-- A still model of a unit (by name, as in Config.Units) standing at the
-- origin facing -Z, for ViewportFrames. Walls get a short wall section.
function UnitRenderer.buildPreview(unitName: string): Model
	local model = Instance.new("Model")
	model.Name = unitName .. "Preview"
	if unitName == "Wall" then
		local wall = Config.Units.Wall
		local p = newPart("Wall", Vector3.new(wall.Thickness, wall.Height * 0.6, 6), model, false)
		p.CFrame = CFrame.new(0, wall.Height * 0.3, 0) * CFrame.Angles(0, math.rad(90), 0)
		p.Color = BrickColor.new("Sand green").Color
		for i = -1, 1 do
			local head = newPart("Head", Vector3.new(0.6, 0.6, 0.6), model, false)
			head.CFrame = CFrame.new(i * 2, wall.Height * 0.6 + 0.3, 0)
			head.Color = ZOMBIE_SKIN
		end
		return model
	end
	local kind = Snapshot.KindByName[unitName] or Kind.Zombie
	local style = styleOf(kind)
	local parts = makeParts(kind, model)
	colorParts(parts, kind, true)
	local cframes = {}
	local armL, armR = armAngles(style.pose, State.Idle, 0, 0, 0)
	if style.pose == "sword" then
		armR = math.rad(70)
	end
	poseInto(style, CFrame.new(), CFrame.new(), armL, armR, 0, THROW_REST, cframes, 0)
	for i, part in parts do
		part.CFrame = cframes[i]
	end
	return model
end

function UnitRenderer.getStats(): { drawn: number, kbps: number }
	return stats
end

function UnitRenderer.start()
	folder = Instance.new("Folder")
	folder.Name = "UnitVisuals"
	folder.Parent = workspace

	local remotes = ReplicatedStorage:WaitForChild("Remotes")
	local snapshotEvent = remotes:WaitForChild("Snapshot") :: UnreliableRemoteEvent
	snapshotEvent.OnClientEvent:Connect(onSnapshot)

	RunService:BindToRenderStep("NecroUnits", Enum.RenderPriority.Camera.Value - 1, onRender)
end

return UnitRenderer
