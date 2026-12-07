--!strict
-- Cities. Each starts "held": full of villagers and guarded by a garrison
-- (bigger and stronger in higher tiers, see Config.Cities.Tiers). Kill every
-- one of them and the city is "clear". The first necromancer to stand in a
-- clear city for CaptureTime owns it, and earns the tier's IncomeSpirits
-- every IncomeInterval. Another necromancer standing in it
-- while the owner is away takes it over the same way. Nothing spawns there
-- meanwhile. OwnTime after it was cleared, its people and garrison return and
-- it is held again (whoever owned it loses it).
--
-- State is published for clients as attributes on ReplicatedStorage.Cities.<i>:
--   Name, Tier, Income, X, Z, Radius, State ("held" | "clear" | "owned"),
--   Population, OwnerId, OwnerName, EndsAt (server time), Capture (0-1),
--   CapturerId.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local NpcService = require(script.Parent.NpcService)
local SoldierService = require(script.Parent.SoldierService)
local ProgressionService = require(script.Parent.ProgressionService)

local CITY = Config.Cities

type CityState = "held" | "clear" | "owned"

type City = {
	index: number,
	name: string,
	x: number,
	z: number,
	radius: number,
	tier: any, -- its Config.Cities.Tiers entry
	flag: BasePart?,
	village: NpcService.Village,
	garrison: SoldierService.Group?,
	state: CityState,
	owner: Player?,
	endsAt: number, -- os.clock() when it refills (clear / owned)
	capturer: Player?,
	capture: number, -- 0-1
	incomeTimer: number,
	info: Folder,
}

local FLAG_COLORS: { [CityState]: Color3 } = {
	held = Color3.fromRGB(180, 30, 30),
	clear = Color3.fromRGB(235, 235, 235),
	owned = Color3.fromRGB(120, 60, 200),
}

local CityService = {}

local cities: { City } = {}
local folder: Folder

local function population(city: City): number
	local n = city.village.alive
	if city.garrison then
		n += SoldierService.aliveCount(city.garrison)
	end
	return n
end

local function refill(city: City)
	city.village.paused = false
	NpcService.fill(city.village, city.tier.Villagers)
	local composition = {}
	for name, range in city.tier.Garrison do
		composition[name] = math.random(range[1], range[2])
	end
	-- Defenders chase necromancers a little way outside the city.
	city.garrison = SoldierService.spawnGarrison(city.x, city.z, composition, city.radius + 25)
	city.state = "held"
	city.owner, city.capturer, city.capture = nil, nil, 0
end

local function publish(city: City)
	local info = city.info
	local remaining = math.max(city.endsAt - os.clock(), 0)
	info:SetAttribute("State", city.state)
	info:SetAttribute("Population", population(city))
	info:SetAttribute("OwnerId", if city.owner then city.owner.UserId else 0)
	info:SetAttribute("OwnerName", if city.owner then city.owner.DisplayName else "")
	info:SetAttribute("EndsAt", if city.state == "held" then 0 else math.floor(workspace:GetServerTimeNow() + remaining))
	info:SetAttribute("Capture", math.floor(city.capture * 20) / 20)
	info:SetAttribute("CapturerId", if city.capturer then city.capturer.UserId else 0)
	if city.flag then
		city.flag.Color = FLAG_COLORS[city.state]
	end
end

-- Live necromancers standing inside the city.
local function playersInside(city: City): { Player }
	local list = {}
	local r2 = city.radius * city.radius
	for _, player in Players:GetPlayers() do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
			local p = root.Position
			if (p.X - city.x) ^ 2 + (p.Z - city.z) ^ 2 <= r2 then
				table.insert(list, player)
			end
		end
	end
	return list
end

local function stepCity(city: City, dt: number)
	if city.owner and city.owner.Parent == nil then
		city.owner = nil -- left the game
		city.state = "clear"
	end

	if city.state == "held" then
		if population(city) == 0 then
			city.state = "clear"
			city.village.paused = true
			city.garrison = nil
			city.endsAt = os.clock() + CITY.OwnTime
		end
		return
	end

	if os.clock() >= city.endsAt then
		refill(city)
		return
	end

	-- Capturing: one necromancer (not the owner) in the city, with the owner away.
	local inside = playersInside(city)
	local ownerHere = city.owner ~= nil and table.find(inside, city.owner :: Player) ~= nil
	local challenger: Player? = nil
	local contested = false
	for _, player in inside do
		if player ~= city.owner then
			if challenger then
				contested = true
			end
			challenger = player
		end
	end
	if ownerHere or contested or not challenger then
		if not contested then
			city.capture = math.max(city.capture - dt / CITY.CaptureTime, 0)
		end
		if city.capture == 0 then
			city.capturer = nil
		end
	else
		if city.capturer ~= challenger then
			city.capturer, city.capture = challenger, 0
		end
		city.capture += dt / CITY.CaptureTime
		if city.capture >= 1 then
			city.owner, city.state = challenger, "owned"
			city.capturer, city.capture = nil, 0
			city.incomeTimer = 0
		end
	end

	-- Income.
	if city.state == "owned" and city.owner then
		city.incomeTimer += dt
		if city.incomeTimer >= CITY.IncomeInterval then
			city.incomeTimer -= CITY.IncomeInterval
			ProgressionService.addSpirits(city.owner :: Player, city.tier.IncomeSpirits)
		end
	end
end

local publishTimer = 0

function CityService.step(dt: number)
	for _, city in cities do
		stepCity(city, dt)
	end
	publishTimer += dt
	if publishTimer >= 0.25 then
		publishTimer = 0
		for _, city in cities do
			publish(city)
		end
	end
end

function CityService.start(mapCities: { { x: number, z: number, radius: number, tier: number, name: string, flag: BasePart? } })
	folder = Instance.new("Folder")
	folder.Name = "Cities"
	for i, c in mapCities do
		local info = Instance.new("Folder")
		info.Name = tostring(i)
		local tier = CITY.Tiers[c.tier] or CITY.Tiers[1]
		info:SetAttribute("Name", c.name)
		info:SetAttribute("Tier", c.tier)
		info:SetAttribute("Income", tier.IncomeSpirits)
		info:SetAttribute("X", c.x)
		info:SetAttribute("Z", c.z)
		info:SetAttribute("Radius", c.radius)
		info.Parent = folder
		local city: City = {
			index = i,
			name = c.name,
			x = c.x,
			z = c.z,
			radius = c.radius,
			tier = tier,
			flag = c.flag,
			village = NpcService.addVillage(c.x, c.z, tier.Villagers, c.radius * 0.8),
			garrison = nil,
			state = "held",
			owner = nil,
			endsAt = 0,
			capturer = nil,
			capture = 0,
			incomeTimer = 0,
			info = info,
		}
		refill(city)
		publish(city)
		table.insert(cities, city)
	end
	folder.Parent = ReplicatedStorage
end

return CityService
