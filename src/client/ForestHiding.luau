--!strict
-- Hides other necromancers standing in a forest unless you are in the same
-- forest. (Units are hidden by the server, which never sends them. Characters
-- use normal replication, so this part is client-side only: a known gap an
-- exploiter could get around.)
--
-- Also fades the trees of the forest you are standing in, so you can see
-- yourself and your army among them.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local MapData = require(script.Parent.MapData)

local localPlayer = Players.LocalPlayer

local TREE_FADE = 0.7 -- LocalTransparencyModifier of trees in your own forest

local ForestHiding = {}

-- Tree parts (trunks and leaves) by forest id.
local treesByForest: { [number]: { BasePart } } = {}
local fadedForest = 0

local function addTreePart(part: Instance)
	if not part:IsA("BasePart") or (part.Name ~= "Trunk" and part.Name ~= "Leaves") then
		return
	end
	local id = MapData.forestAt(part.Position.X, part.Position.Z)
	if id == 0 then
		return
	end
	local list = treesByForest[id]
	if not list then
		list = {}
		treesByForest[id] = list
	end
	table.insert(list, part)
	if id == fadedForest then
		part.LocalTransparencyModifier = TREE_FADE
	end
end

local function setForestFade(id: number, amount: number)
	local list = treesByForest[id]
	if list then
		for _, part in list do
			part.LocalTransparencyModifier = amount
		end
	end
end

local function indexTrees()
	local map = workspace:WaitForChild("Map", 30)
	local forests = map and map:WaitForChild("Forests", 30)
	if not forests then
		return
	end
	for _, part in forests:GetChildren() do
		addTreePart(part)
	end
	forests.ChildAdded:Connect(addTreePart) -- in case parts stream in later
end

local hidden: { [Model]: boolean } = {}

local function setHidden(character: Model, hide: boolean)
	if (hidden[character] == true) == hide then
		return
	end
	hidden[character] = if hide then true else nil
	local modifier = if hide then 1 else 0
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") or d:IsA("Decal") then
			local inst: any = d
			inst.LocalTransparencyModifier = modifier
		end
	end
	for _, d in character:GetDescendants() do
		if d:IsA("BillboardGui") then
			d.Enabled = not hide
		end
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = if hide then Enum.HumanoidDisplayDistanceType.None else Enum.HumanoidDisplayDistanceType.Viewer
	end
end

local function rootOf(player: Player): BasePart?
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local elapsed = 0
local function step(dt: number)
	elapsed += dt
	if elapsed < 0.1 then
		return
	end
	elapsed = 0
	if not MapData.isReady() then
		return
	end

	local myRoot = rootOf(localPlayer)
	local myForest = if myRoot then MapData.forestAt(myRoot.Position.X, myRoot.Position.Z) else 0

	if myForest ~= fadedForest then
		setForestFade(fadedForest, 0)
		setForestFade(myForest, TREE_FADE)
		fadedForest = myForest
	end

	for _, other in Players:GetPlayers() do
		if other == localPlayer then
			continue
		end
		local character = other.Character
		local root = rootOf(other)
		if character and root then
			local forest = MapData.forestAt(root.Position.X, root.Position.Z)
			setHidden(character, forest ~= 0 and forest ~= myForest)
		end
	end

	for character in hidden do
		if not character.Parent then
			hidden[character] = nil
		end
	end
end

-- Whether another necromancer is hidden from this client right now.
function ForestHiding.isHidden(character: Model): boolean
	return hidden[character] == true
end

function ForestHiding.start()
	MapData.onReady(function()
		task.spawn(indexTrees)
	end)
	RunService.Heartbeat:Connect(step)
end

return ForestHiding
