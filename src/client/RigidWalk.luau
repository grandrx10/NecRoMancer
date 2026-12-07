--!strict
-- Procedural R6-style walk. Only shoulders, hips and neck move; every other
-- joint stays locked straight. Each client animates every character locally
-- from its velocity.
--
-- Joints may be Motor6Ds or AnimationConstraints (Roblox's avatar joint
-- upgrade); both have a Transform property. Avatar loading swaps body parts
-- after spawn, so a rig is rebuilt whenever its joints change.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)

local WALK = Config.Walk
local FULL_SPEED = Config.Player.WalkSpeed

type Joint = any -- Motor6D or AnimationConstraint

type Rig = {
	r6: boolean,
	root: BasePart,
	leftShoulder: Joint,
	rightShoulder: Joint,
	leftHip: Joint,
	rightHip: Joint,
	neck: Joint?,
	locked: { Joint },
}

type Tracked = {
	rig: Rig?,
	dirty: boolean,
	phase: number,
	blend: number,
	status: string,
}

local RigidWalk = {}

local tracked: { [Model]: Tracked } = {}

local R15_NAMES = { "LeftShoulder", "RightShoulder", "LeftHip", "RightHip", "Neck" }
local R6_NAMES = { "Left Shoulder", "Right Shoulder", "Left Hip", "Right Hip", "Neck" }

local NOT_LOCKED = {
	Root = true,
	RootJoint = true,
}
for _, n in R15_NAMES do
	NOT_LOCKED[n] = true
end
for _, n in R6_NAMES do
	NOT_LOCKED[n] = true
end

local function isJoint(d: Instance): boolean
	return d:IsA("Motor6D") or d:IsA("AnimationConstraint")
end

local function buildRig(character: Model): (Rig?, string)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return nil, "no HumanoidRootPart"
	end

	local joints: { [string]: Joint } = {}
	local locked = {}
	local classes: { [string]: boolean } = {}
	for _, d in character:GetDescendants() do
		if isJoint(d) then
			classes[d.ClassName] = true
			if joints[d.Name] == nil then
				joints[d.Name] = d
			end
			if not NOT_LOCKED[d.Name] then
				table.insert(locked, d)
			end
		end
	end

	local r6 = character:FindFirstChild("Torso") ~= nil
	local names = if r6 then R6_NAMES else R15_NAMES
	local ls, rs, lh, rh = joints[names[1]], joints[names[2]], joints[names[3]], joints[names[4]]

	local classList = {}
	for c in classes do
		table.insert(classList, c)
	end
	local classText = if #classList > 0 then table.concat(classList, "+") else "no joints"

	if not (ls and rs and lh and rh) then
		return nil, string.format("%s joints missing (%s)", if r6 then "R6" else "R15", classText)
	end

	return {
		r6 = r6,
		root = root,
		leftShoulder = ls,
		rightShoulder = rs,
		leftHip = lh,
		rightHip = rh,
		neck = joints[names[5]],
		locked = locked,
	}, string.format("%s ok (%s)", if r6 then "R6" else "R15", classText)
end

local function rigBroken(rig: Rig): boolean
	return rig.root.Parent == nil
		or rig.leftShoulder.Parent == nil
		or rig.rightShoulder.Parent == nil
		or rig.leftHip.Parent == nil
		or rig.rightHip.Parent == nil
end

local function trackCharacter(character: Model)
	local t: Tracked = { rig = nil, dirty = true, phase = 0, blend = 0, status = "waiting" }
	tracked[character] = t
	local function markDirty(d: Instance)
		if isJoint(d) then
			t.dirty = true
		end
	end
	character.DescendantAdded:Connect(markDirty)
	character.DescendantRemoving:Connect(markDirty)
	character.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			tracked[character] = nil
		end
	end)
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(trackCharacter)
	if player.Character then
		trackCharacter(player.Character)
	end
end

local function setTransform(joint: Joint, cf: CFrame)
	joint.Transform = cf
end

local function step(dt: number)
	for character, t in tracked do
		if t.dirty or (t.rig and rigBroken(t.rig :: Rig)) then
			t.rig, t.status = buildRig(character)
			t.dirty = false
		end
		local rig = t.rig
		if not rig then
			continue
		end

		local velocity = rig.root.AssemblyLinearVelocity
		local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
		local moving = math.clamp(speed / FULL_SPEED, 0, 1)

		t.blend += (moving - t.blend) * (1 - math.exp(-WALK.BlendSharpness * dt))
		t.phase = (t.phase + speed * dt * WALK.StepsPerStud) % (2 * math.pi)

		local s = math.sin(t.phase) * t.blend
		local arm = s * WALK.ArmSwing
		local leg = s * WALK.LegSwing
		local sway = s * WALK.NeckSway

		if rig.r6 then
			-- R6 joint frames are turned sideways and mirrored, so both sides
			-- rotate about Z with the same sign (as Roblox's R6 Animate does).
			setTransform(rig.leftShoulder, CFrame.Angles(0, 0, arm))
			setTransform(rig.rightShoulder, CFrame.Angles(0, 0, arm))
			setTransform(rig.leftHip, CFrame.Angles(0, 0, -leg))
			setTransform(rig.rightHip, CFrame.Angles(0, 0, -leg))
			if rig.neck then
				setTransform(rig.neck, CFrame.Angles(0, 0, sway))
			end
		else
			-- Positive X rotation swings a limb forward. Opposite arm and leg move together.
			setTransform(rig.leftShoulder, CFrame.Angles(arm, 0, 0))
			setTransform(rig.rightShoulder, CFrame.Angles(-arm, 0, 0))
			setTransform(rig.leftHip, CFrame.Angles(-leg, 0, 0))
			setTransform(rig.rightHip, CFrame.Angles(leg, 0, 0))
			if rig.neck then
				setTransform(rig.neck, CFrame.Angles(0, sway, 0))
			end
		end
		for _, joint in rig.locked do
			setTransform(joint, CFrame.identity)
		end
	end
end

-- Status of the local player's rig, for the debug overlay.
function RigidWalk.getStatus(): string
	local character = Players.LocalPlayer.Character
	local t = character and tracked[character]
	return if t then t.status else "no character"
end

function RigidWalk.start()
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
	RunService.PreSimulation:Connect(step)
end

return RigidWalk
