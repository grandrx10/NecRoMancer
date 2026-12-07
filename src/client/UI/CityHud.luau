--!strict
-- City status on screen. While you stand in a city a banner says who holds
-- it and what to do (with a capture bar), and a line under the top bar lists
-- the cities you own, their income and time left, warning you when one is
-- being taken. Reads the attributes CityService publishes on
-- ReplicatedStorage.Cities.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage.Shared.Config)

local CITY = Config.Cities
local player = Players.LocalPlayer

local HELD = Color3.fromRGB(200, 50, 50)
local CLEAR = Color3.fromRGB(235, 235, 235)
local MINE = Color3.fromRGB(150, 100, 255)
local THEIRS = Color3.fromRGB(240, 150, 40)

local CityHud = {}

local citiesFolder: Instance? = nil
local banner: Frame
local bannerTitle: TextLabel
local bannerText: TextLabel
local barBack: Frame
local barFill: Frame
local ownedLabel: TextLabel

-- Waits (up to 15 s) for the server's city data to arrive.
function CityHud.waitForCities()
	if not citiesFolder then
		citiesFolder = ReplicatedStorage:WaitForChild("Cities", 15)
	end
end

-- Every city's info folder (empty until the data arrives). Never yields.
function CityHud.getCities(): { Folder }
	if not citiesFolder then
		citiesFolder = ReplicatedStorage:FindFirstChild("Cities")
	end
	local list = {}
	if citiesFolder then
		for _, c in citiesFolder:GetChildren() do
			if c:IsA("Folder") then
				table.insert(list, c)
			end
		end
	end
	return list
end

local function attr(info: Instance, name: string): any
	return info:GetAttribute(name)
end

-- Map / banner colour of a city for this player.
function CityHud.colorFor(info: Instance): Color3
	local state = attr(info, "State")
	if state == "owned" then
		return if attr(info, "OwnerId") == player.UserId then MINE else THEIRS
	elseif state == "clear" then
		return CLEAR
	end
	return HELD
end

local function timeLeft(info: Instance): string
	local endsAt = attr(info, "EndsAt")
	local s = if typeof(endsAt) == "number" then math.max(0, math.floor(endsAt - workspace:GetServerTimeNow())) else 0
	return string.format("%d:%02d", s // 60, s % 60)
end

local function label(parent: Instance, size: number, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = Enum.Font.GothamBold
	l.TextSize = size
	l.TextColor3 = Color3.new(1, 1, 1)
	l.TextStrokeTransparency = 0.5
	l.Text = ""
	local target: any = l
	for k, v in props do
		target[k] = v
	end
	l.Parent = parent
	return l
end

local function cityAt(x: number, z: number): Instance?
	for _, info in CityHud.getCities() do
		local cx, cz, r = attr(info, "X"), attr(info, "Z"), attr(info, "Radius")
		if typeof(cx) == "number" and typeof(cz) == "number" and typeof(r) == "number" then
			if (x - cx) ^ 2 + (z - cz) ^ 2 <= r * r then
				return info
			end
		end
	end
	return nil
end

local function incomeOf(info: Instance): number
	local income = attr(info, "Income")
	return if typeof(income) == "number" then income else 1
end

-- "Ravenmoor (tier 2)".
function CityHud.titleOf(info: Instance): string
	local tier = attr(info, "Tier")
	return string.format("%s (tier %d)", tostring(attr(info, "Name") or "City"), if typeof(tier) == "number" then tier else 1)
end

local function describe(info: Instance): (string, string, number?)
	local name = CityHud.titleOf(info)
	local state = attr(info, "State")
	local capture = attr(info, "Capture")
	local capturer = attr(info, "CapturerId")
	local capturing = typeof(capture) == "number" and capture > 0
	if state == "held" then
		return name, string.format("%d defenders and villagers left. Kill them all to take the city.", attr(info, "Population") or 0), nil
	elseif state == "clear" then
		if capturing and capturer == player.UserId then
			return name, "Claiming the city... stay inside!", capture
		elseif capturing then
			return name, "Another necromancer is claiming it!", capture
		end
		return name, "Undefended! Stand here to claim it.", nil
	end
	-- Owned.
	local mine = attr(info, "OwnerId") == player.UserId
	if mine then
		local income = incomeOf(info)
		return name .. "  (yours)", string.format("+%d spirit%s every %d s. Its people return in %s.", income, if income == 1 then "" else "s", CITY.IncomeInterval, timeLeft(info)), nil
	end
	local text = string.format("Owned by %s. Stand here while they're away to take it. (%s left)", tostring(attr(info, "OwnerName")), timeLeft(info))
	return name, text, if capturing and capturer == player.UserId then capture else nil
end

local elapsed = 0
local function update(dt: number)
	elapsed += dt
	if elapsed < 0.1 then
		return
	end
	elapsed = 0

	-- Banner for the city you're standing in.
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local here = if root and root:IsA("BasePart") then cityAt(root.Position.X, root.Position.Z) else nil
	if here then
		local title, text, progress = describe(here)
		banner.Visible = true
		bannerTitle.Text = title
		bannerTitle.TextColor3 = CityHud.colorFor(here)
		bannerText.Text = text
		barBack.Visible = progress ~= nil
		barFill.Size = UDim2.fromScale(math.clamp(progress or 0, 0, 1), 1)
	else
		banner.Visible = false
	end

	-- Cities you own.
	local parts = {}
	for _, info in CityHud.getCities() do
		if attr(info, "State") == "owned" and attr(info, "OwnerId") == player.UserId then
			local name = tostring(attr(info, "Name"))
			local capture = attr(info, "Capture")
			if typeof(capture) == "number" and capture > 0 then
				table.insert(parts, string.format("%s is being taken!", name))
			else
				table.insert(parts, string.format("%s +%d %s", name, incomeOf(info), timeLeft(info)))
			end
		end
	end
	ownedLabel.Visible = #parts > 0
	if #parts > 0 then
		ownedLabel.Text = string.format("Your cities (spirits every %d s):  %s", CITY.IncomeInterval, table.concat(parts, ",  "))
	end
end

function CityHud.start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "CityHud"
	gui.ResetOnSpawn = false

	ownedLabel = label(gui, 14, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 48),
		Size = UDim2.fromOffset(600, 20),
		TextColor3 = MINE:Lerp(Color3.new(1, 1, 1), 0.4),
		Visible = false,
	})

	banner = Instance.new("Frame")
	banner.AnchorPoint = Vector2.new(0.5, 0)
	banner.Position = UDim2.new(0.5, 0, 0, 74)
	banner.Size = UDim2.fromOffset(520, 66)
	banner.BackgroundColor3 = Color3.fromRGB(20, 15, 28)
	banner.BackgroundTransparency = 0.2
	banner.BorderSizePixel = 0
	banner.Visible = false
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 10)
	c.Parent = banner
	banner.Parent = gui
	bannerTitle = label(banner, 20, { Position = UDim2.fromOffset(0, 6), Size = UDim2.new(1, 0, 0, 24), Font = Enum.Font.Fantasy })
	bannerText = label(banner, 13, { Position = UDim2.fromOffset(10, 30), Size = UDim2.new(1, -20, 0, 18), Font = Enum.Font.Gotham })
	barBack = Instance.new("Frame")
	barBack.Position = UDim2.new(0, 40, 1, -12)
	barBack.Size = UDim2.new(1, -80, 0, 6)
	barBack.BackgroundColor3 = Color3.fromRGB(50, 40, 70)
	barBack.BorderSizePixel = 0
	barBack.Visible = false
	barBack.Parent = banner
	barFill = Instance.new("Frame")
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = MINE
	barFill.BorderSizePixel = 0
	barFill.Parent = barBack

	gui.Parent = player:WaitForChild("PlayerGui")
	RunService.Heartbeat:Connect(update)
end

return CityHud
