--!strict
-- Procedural map: generates the grid from a seed, then builds the blocky
-- world from it.
--
-- Order: border -> mountains -> rivers -> bridges -> cities -> villages ->
-- forests -> connectivity
-- check (small sealed pockets are filled in; a sealed-off large area rerolls
-- the seed). Same-type neighbouring cells are merged into big parts.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Grid = require(ReplicatedStorage.Shared.Grid)

local WORLD = Config.World
local SIZE = Grid.Size
local CELL = Grid.CellSize
local HALF = Grid.HalfExtent
local C = Grid.Cell

export type Map = {
	seed: number,
	cells: buffer,
	heights: buffer, -- mountain step height per cell (1-4), 0 elsewhere
	forestIds: buffer,
	villages: { { x: number, z: number } },
	cities: { City },
}

-- A large town that players capture (see CityService). Tier 1-3 (see
-- Config.Cities.Tiers). `radius` is in studs; `flag` is set by build.
export type City = { x: number, z: number, radius: number, cells: number, tier: number, name: string, flag: BasePart? }

local CITY_NAMES = {
	"Ravenmoor",
	"Ashford",
	"Greywatch",
	"Highmarsh",
	"Thornwall",
	"Dunhollow",
	"Kingsbridge",
	"Stonehelm",
	"Brackenford",
	"Westmere",
}
local TIERS = Config.Cities.Tiers

local MapGen = {}

local function range(rng: Random, r: { number }): number
	return rng:NextInteger(r[1], r[2])
end

local function distToSegment(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	local dx, dz = bx - ax, bz - az
	local len2 = dx * dx + dz * dz
	local t = if len2 > 0 then math.clamp(((px - ax) * dx + (pz - az) * dz) / len2, 0, 1) else 0
	local cx, cz = ax + dx * t, az + dz * t
	return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
end

local function paintDisc(cells: buffer, x: number, z: number, radius: number, cell: number, onlyOver: number?)
	for cz = math.floor(z - radius), math.ceil(z + radius) do
		for cx = math.floor(x - radius), math.ceil(x + radius) do
			if Grid.inBounds(cx, cz) and (cx - x) ^ 2 + (cz - z) ^ 2 <= radius * radius then
				if onlyOver == nil or Grid.get(cells, cx, cz) == onlyOver then
					Grid.set(cells, cx, cz, cell)
				end
			end
		end
	end
end

-- Generation (pure data) ---------------------------------------------------------

-- `strict`: reroll if a sizeable area is sealed off. The last attempt is not
-- strict so the server always gets a map.
local function generateOnce(seed: number, strict: boolean): Map?
	local rng = Random.new(seed)
	local noiseZ = (seed % 1000) + 0.5
	local cells = Grid.new()
	local heights = buffer.create(SIZE * SIZE)

	-- 1a. A mountain border around the whole map, with a ragged inner edge.
	for cz = 1, SIZE do
		for cx = 1, SIZE do
			local edgeDist = math.min(cx - 1, cz - 1, SIZE - cx, SIZE - cz)
			local thickness = 3.5 + math.noise(cx * 0.12, cz * 0.12, noiseZ + 200) * 4
			if edgeDist < thickness then
				Grid.set(cells, cx, cz, C.Mountain)
				local h = math.clamp(4 - math.floor(edgeDist / math.max(thickness, 1) * 4), 1, 4)
				buffer.writeu8(heights, Grid.offset(cx, cz), h)
			end
		end
	end

	-- 1b. Mountain ranges: ridges with a noisy edge, stepped up towards their spine.
	for r = 1, range(rng, WORLD.MountainRanges) do
		local mx, mz = rng:NextNumber(20, SIZE - 20), rng:NextNumber(20, SIZE - 20)
		local angle = rng:NextNumber(0, 2 * math.pi)
		local halfLen = rng:NextNumber(8, 18)
		local width = rng:NextNumber(3, 5.5)
		local ax, az = mx - math.cos(angle) * halfLen, mz - math.sin(angle) * halfLen
		local bx, bz = mx + math.cos(angle) * halfLen, mz + math.sin(angle) * halfLen
		local reach = width + 3
		for cz = math.floor(math.min(az, bz) - reach), math.ceil(math.max(az, bz) + reach) do
			for cx = math.floor(math.min(ax, bx) - reach), math.ceil(math.max(ax, bx) + reach) do
				if Grid.inBounds(cx, cz) then
					local d = distToSegment(cx, cz, ax, az, bx, bz)
					local w = width + math.noise(cx * 0.18, cz * 0.18, noiseZ + r) * 3
					if d < w then
						Grid.set(cells, cx, cz, C.Mountain)
						local h = math.clamp(1 + math.floor((1 - d / w) * 4), 1, 4)
						local o = Grid.offset(cx, cz)
						buffer.writeu8(heights, o, math.max(buffer.readu8(heights, o), h))
					end
				end
			end
		end
	end

	-- 2. Rivers: meander from one map edge to another.
	local rivers: { { { x: number, z: number } } } = {}
	local riverRadius = WORLD.RiverWidthCells / 2
	for r = 1, range(rng, WORLD.RiverCount) do
		local side = rng:NextInteger(0, 3)
		local t = rng:NextNumber(25, SIZE - 25)
		local x, z, base
		if side == 0 then
			x, z, base = t, 0, math.pi / 2 -- north edge, heading south
		elseif side == 1 then
			x, z, base = SIZE + 1, t, math.pi -- east edge, heading west
		elseif side == 2 then
			x, z, base = t, SIZE + 1, -math.pi / 2 -- south edge, heading north
		else
			x, z, base = 0, t, 0 -- west edge, heading east
		end
		base += rng:NextNumber(-0.35, 0.35)
		local path = {}
		for i = 1, SIZE * 3 do
			local dir = base + math.noise(i * 0.04, r * 7.3, noiseZ) * 1.6
			x += math.cos(dir)
			z += math.sin(dir)
			if x < -2 or x > SIZE + 3 or z < -2 or z > SIZE + 3 then
				break
			end
			table.insert(path, { x = x, z = z })
			paintDisc(cells, x, z, riverRadius, C.Water)
			-- Rivers cut through mountains.
			for cz = math.floor(z - riverRadius), math.ceil(z + riverRadius) do
				for cx = math.floor(x - riverRadius), math.ceil(x + riverRadius) do
					if Grid.inBounds(cx, cz) and Grid.get(cells, cx, cz) == C.Water then
						buffer.writeu8(heights, Grid.offset(cx, cz), 0)
					end
				end
			end
		end
		table.insert(rivers, path)
	end

	-- 3. Bridges: 1-2 per river, far apart, with land on both banks.
	local minSpacing = WORLD.BridgeMinSpacing / CELL
	for _, path in rivers do
		local placed: { { x: number, z: number } } = {}
		local want = range(rng, WORLD.BridgesPerRiver)
		for _ = 1, 60 do
			if #placed >= want or #path < 20 then
				break
			end
			local p = path[rng:NextInteger(math.floor(#path * 0.1) + 1, math.ceil(#path * 0.9))]
			if not Grid.inBounds(math.floor(p.x), math.floor(p.z)) then
				continue
			end
			local ok = true
			for _, q in placed do
				if (q.x - p.x) ^ 2 + (q.z - p.z) ^ 2 < minSpacing * minSpacing then
					ok = false
				end
			end
			-- Avoid mountain banks.
			for cz = math.floor(p.z - 4), math.ceil(p.z + 4) do
				for cx = math.floor(p.x - 4), math.ceil(p.x + 4) do
					if Grid.get(cells, cx, cz) == C.Mountain then
						ok = false
					end
				end
			end
			if ok then
				table.insert(placed, p)
				paintDisc(cells, p.x, p.z, riverRadius + 1.2, C.Bridge, C.Water)
			end
		end
	end

	-- 4a. Cities: big open areas, far apart. Bigger tiers first (they need
	-- more room). Tier 2 gets an L of wall at each corner; tier 3 a full ring
	-- of wall with 1-3 gates.
	local cities: { City } = {}
	local citySpacing = WORLD.CityMinSpacing / CELL
	local wantCities = range(rng, WORLD.CityCount)
	local names = table.clone(CITY_NAMES)
	for index = 1, wantCities do
		local tierNum = WORLD.CityTierPlan[index] or 1
		local tier = TIERS[tierNum]
		local cityR = tier.RadiusCells
		local clear = cityR + 3
		for _ = 1, 300 do
			local vx, vz = rng:NextInteger(clear + 6, SIZE - clear - 6), rng:NextInteger(clear + 6, SIZE - clear - 6)
			local ok = true
			for _, c in cities do
				local cx, cz = Grid.worldToCell(c.x, c.z)
				if (cx - vx) ^ 2 + (cz - vz) ^ 2 < citySpacing * citySpacing then
					ok = false
					break
				end
			end
			if ok then
				for cz = vz - clear, vz + clear do
					for cx = vx - clear, vx + clear do
						if Grid.get(cells, cx, cz) ~= C.Grass then
							ok = false
							break
						end
					end
					if not ok then
						break
					end
				end
			end
			if not ok then
				continue
			end

			if tier.Walls == "none" then
				paintDisc(cells, vx, vz, cityR, C.Village)
			else
				-- A square town; walls on its edge.
				for cz = vz - cityR, vz + cityR do
					for cx = vx - cityR, vx + cityR do
						Grid.set(cells, cx, cz, C.Village)
					end
				end
				-- Gate sides for a ring (0 north, 1 east, 2 south, 3 west).
				local gates: { [number]: boolean } = {}
				if tier.Walls == "ring" then
					local sides = { 0, 1, 2, 3 }
					for _ = 1, range(rng, tier.Gates or { 1, 1 }) do
						gates[table.remove(sides, rng:NextInteger(1, #sides)) :: number] = true
					end
				end
				local gapHalf = math.floor(cityR * 0.45)
				for d = -cityR, cityR do
					-- Each side: (cell x, cell z, side, position along the side).
					for _, w in { { vx + d, vz - cityR, 0 }, { vx + cityR, vz + d, 1 }, { vx + d, vz + cityR, 2 }, { vx - cityR, vz + d, 3 } } do
						local wall
						if tier.Walls == "ring" then
							wall = not (gates[w[3]] and math.abs(d) <= 1) -- 3-cell gate mid-side
						else
							wall = math.abs(d) > gapHalf -- corners only
						end
						if wall then
							Grid.set(cells, w[1], w[2], C.CityWall)
						end
					end
				end
			end
			local wx, wz = Grid.cellToWorld(vx, vz)
			local name = table.remove(names, rng:NextInteger(1, #names)) or "City"
			table.insert(cities, { x = wx, z = wz, radius = cityR * CELL, cells = cityR, tier = tierNum, name = name, flag = nil })
			break
		end
	end

	-- 4b. Villages on open grass, far apart (and away from cities).
	local villages: { { x: number, z: number } } = {}
	local villageSpacing = WORLD.VillageMinSpacing / CELL
	local wantVillages = range(rng, WORLD.VillageCount)
	for _ = 1, 600 do
		if #villages >= wantVillages then
			break
		end
		local vx, vz = rng:NextInteger(12, SIZE - 12), rng:NextInteger(12, SIZE - 12)
		local ok = true
		for cz = vz - 6, vz + 6 do
			for cx = vx - 6, vx + 6 do
				if Grid.get(cells, cx, cz) ~= C.Grass then
					ok = false
				end
			end
		end
		for _, v in villages do
			local cx, cz = Grid.worldToCell(v.x, v.z)
			if (cx - vx) ^ 2 + (cz - vz) ^ 2 < villageSpacing * villageSpacing then
				ok = false
			end
		end
		for _, c in cities do
			local cx, cz = Grid.worldToCell(c.x, c.z)
			if (cx - vx) ^ 2 + (cz - vz) ^ 2 < (c.cells * 1.42 + villageSpacing * 0.6) ^ 2 then
				ok = false
			end
		end
		if ok then
			paintDisc(cells, vx, vz, 4.5, C.Village)
			local wx, wz = Grid.cellToWorld(vx, vz)
			table.insert(villages, { x = wx, z = wz })
		end
	end
	if #villages < WORLD.VillageCount[1] and strict then
		return nil
	end

	-- 5. Forests: a second noise layer, on grass only, kept off villages.
	for cz = 1, SIZE do
		for cx = 1, SIZE do
			if Grid.get(cells, cx, cz) == C.Grass then
				local n = math.noise(cx * 0.055, cz * 0.055, noiseZ + 50) + 0.4 * math.noise(cx * 0.17, cz * 0.17, noiseZ + 80)
				if n > 0.22 then
					local nearVillage = false
					for _, v in villages do
						local vx, vz = Grid.worldToCell(v.x, v.z)
						if (cx - vx) ^ 2 + (cz - vz) ^ 2 < 9 * 9 then
							nearVillage = true
							break
						end
					end
					for _, c in cities do
						local vx, vz = Grid.worldToCell(c.x, c.z)
						if (cx - vx) ^ 2 + (cz - vz) ^ 2 < (c.cells * 1.42 + 4) ^ 2 then
							nearVillage = true
							break
						end
					end
					if not nearVillage then
						Grid.set(cells, cx, cz, C.Forest)
					end
				end
			end
		end
	end

	-- 6. Connectivity: flood-fill walkable cells into regions.
	local region = buffer.create(SIZE * SIZE * 2)
	local sizes: { number } = {}
	local stack: { number } = {}
	for start = 0, SIZE * SIZE - 1 do
		if Grid.isWalkableType(buffer.readu8(cells, start)) and buffer.readu16(region, start * 2) == 0 then
			local id = #sizes + 1
			sizes[id] = 0
			buffer.writeu16(region, start * 2, id)
			table.insert(stack, start)
			while #stack > 0 do
				local i = table.remove(stack) :: number
				sizes[id] += 1
				local cx, cz = i % SIZE, i // SIZE
				for _, d in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
					local nx, nz = cx + d[1], cz + d[2]
					if nx >= 0 and nx < SIZE and nz >= 0 and nz < SIZE then
						local j = nz * SIZE + nx
						if Grid.isWalkableType(buffer.readu8(cells, j)) and buffer.readu16(region, j * 2) == 0 then
							buffer.writeu16(region, j * 2, id)
							table.insert(stack, j)
						end
					end
				end
			end
		end
	end
	local main, mainSize = 0, 0
	for id, n in sizes do
		if n > mainSize then
			main, mainSize = id, n
		end
	end
	for id, n in sizes do
		if id ~= main and n > 40 and strict then
			return nil -- a real area is sealed off: reroll
		end
	end
	-- Fill tiny sealed pockets so nothing spawns there.
	for i = 0, SIZE * SIZE - 1 do
		local id = buffer.readu16(region, i * 2)
		if id ~= 0 and id ~= main then
			buffer.writeu8(cells, i, C.Mountain)
			buffer.writeu8(heights, i, 1)
		end
	end
	-- Villages must be reachable.
	for i = #villages, 1, -1 do
		local cx, cz = Grid.worldToCell(villages[i].x, villages[i].z)
		if buffer.readu16(region, Grid.offset(cx, cz) * 2) ~= main then
			if strict then
				return nil
			end
			table.remove(villages, i)
		end
	end
	for i = #cities, 1, -1 do
		local cx, cz = Grid.worldToCell(cities[i].x, cities[i].z)
		if buffer.readu16(region, Grid.offset(cx, cz) * 2) ~= main then
			if strict then
				return nil
			end
			table.remove(cities, i)
		end
	end

	local forestIds = Grid.labelForests(cells)
	return { seed = seed, cells = cells, heights = heights, forestIds = forestIds, villages = villages, cities = cities }
end

function MapGen.generate(seed: number?): Map
	local s = seed or Random.new():NextInteger(1, 2 ^ 30)
	local ATTEMPTS = 30
	for attempt = 0, ATTEMPTS do
		local map = generateOnce(s + attempt * 7919, attempt < ATTEMPTS)
		if map then
			if attempt > 0 then
				print(string.format("MapGen: seed %d (after %d rerolls)", map.seed, attempt))
			end
			return map
		end
	end
	error("MapGen: could not generate a map")
end

-- Building the world ------------------------------------------------------------------

local function shade(rng: Random, color: Color3, amount: number): Color3
	local k = rng:NextNumber(-amount, amount)
	if k >= 0 then
		return color:Lerp(Color3.new(1, 1, 1), k)
	end
	return color:Lerp(Color3.new(0, 0, 0), -k)
end

local function block(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, collide: boolean): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = collide
	p.CanTouch = false
	p.CanQuery = collide
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Parent = parent
	return p
end

-- World-space centre and size of a cell rectangle.
local function rectArea(r: Grid.Rect): (number, number, number, number)
	local x0 = (r.cx - 1) * CELL - HALF
	local z0 = (r.cz - 1) * CELL - HALF
	return x0 + r.w * CELL / 2, z0 + r.h * CELL / 2, r.w * CELL, r.h * CELL
end

local GRASS = BrickColor.new("Bright green").Color:Lerp(BrickColor.new("Earth green").Color, 0.35)
local FOREST_FLOOR = BrickColor.new("Earth green").Color
local WATER = BrickColor.new("Bright blue").Color
local BRIDGE = BrickColor.new("Reddish brown").Color
local DIRT = BrickColor.new("Brick yellow").Color
local ROCK = { BrickColor.new("Dark stone grey").Color, BrickColor.new("Medium stone grey").Color }
local SNOW = BrickColor.new("Institutional white").Color
local TRUNK = BrickColor.new("Brown").Color
local LEAVES = { BrickColor.new("Dark green").Color, BrickColor.new("Earth green").Color, BrickColor.new("Bright green").Color }
local HOUSE_WALLS = { BrickColor.new("Brick yellow").Color, BrickColor.new("Nougat").Color, BrickColor.new("Light orange").Color }
local ROOFS = { BrickColor.new("Bright red").Color, BrickColor.new("Reddish brown").Color, BrickColor.new("Dark orange").Color }

function MapGen.build(map: Map)
	local rng = Random.new(map.seed + 1)
	local cells = map.cells
	local root = Instance.new("Folder")
	root.Name = "Map"

	local function isCell(t: number)
		return function(cx: number, cz: number): boolean
			return Grid.get(cells, cx, cz) == t
		end
	end

	-- Grass: the baseplate, with patchy shading so wide fields aren't flat.
	local baseplate = workspace:FindFirstChild("Baseplate")
	if baseplate and baseplate:IsA("BasePart") then
		baseplate.Color = GRASS
	end
	local grassFolder = Instance.new("Folder")
	grassFolder.Name = "GrassShade"
	grassFolder.Parent = root
	for _, r in Grid.greedyRects(function(cx, cz)
		return Grid.get(cells, cx, cz) == C.Grass and math.noise(cx * 0.21, cz * 0.21, 3.7) > 0.15
	end) do
		local x, z, w, h = rectArea(r)
		block(grassFolder, "Grass", Vector3.new(w, 0.04, h), CFrame.new(x, 0.02, z), shade(rng, GRASS, 0.06), false)
	end

	-- Water (with invisible walls so necromancers can't wade in).
	local waterFolder = Instance.new("Folder")
	waterFolder.Name = "Water"
	waterFolder.Parent = root
	for _, r in Grid.greedyRects(isCell(C.Water)) do
		local x, z, w, h = rectArea(r)
		block(waterFolder, "Water", Vector3.new(w, 0.2, h), CFrame.new(x, 0.05, z), shade(rng, WATER, 0.05), false)
		local wall = block(waterFolder, "WaterWall", Vector3.new(w, 14, h), CFrame.new(x, 7, z), WATER, true)
		wall.Transparency = 1
		wall.CanQuery = false
	end

	-- Bridges.
	for _, r in Grid.greedyRects(isCell(C.Bridge)) do
		local x, z, w, h = rectArea(r)
		block(root, "Bridge", Vector3.new(w, 0.5, h), CFrame.new(x, 0.25, z), shade(rng, BRIDGE, 0.05), true)
	end

	-- Village plazas and houses.
	for _, r in Grid.greedyRects(isCell(C.Village)) do
		local x, z, w, h = rectArea(r)
		block(root, "Plaza", Vector3.new(w, 0.1, h), CFrame.new(x, 0.05, z), shade(rng, DIRT, 0.04), false)
	end
	-- Houses are scenery: nothing collides with them (units and villagers
	-- couldn't path around them anyway), and each client fades the ones near
	-- its necromancer (NearFade) so nobody is hidden behind them.
	local houseFolder = Instance.new("Folder")
	houseFolder.Name = "Houses"
	houseFolder.Parent = root
	local function fadePart(p: BasePart)
		p.CanCollide = false
		p.CanQuery = false
		p:SetAttribute("FadeNear", true)
	end
	local function house(hx: number, hz: number, towardX: number, towardZ: number, scale: number)
		local cx, cz = Grid.worldToCell(hx, hz)
		if Grid.get(cells, cx, cz) ~= C.Village and Grid.get(cells, cx, cz) ~= C.Grass then
			return
		end
		local bw, bd, bh = rng:NextNumber(7, 10) * scale, rng:NextNumber(7, 10) * scale, rng:NextNumber(5, 7) * scale
		local face = CFrame.lookAt(Vector3.new(hx, 0, hz), Vector3.new(towardX, 0, towardZ))
		fadePart(block(houseFolder, "House", Vector3.new(bw, bh, bd), face * CFrame.new(0, bh / 2, 0), shade(rng, HOUSE_WALLS[rng:NextInteger(1, #HOUSE_WALLS)], 0.05), false))
		local roofColor = shade(rng, ROOFS[rng:NextInteger(1, #ROOFS)], 0.05)
		fadePart(block(houseFolder, "Roof", Vector3.new(bw + 1, 1.2, bd + 1), face * CFrame.new(0, bh + 0.6, 0), roofColor, false))
		fadePart(block(houseFolder, "Roof", Vector3.new(bw * 0.6, 1.2, bd + 1), face * CFrame.new(0, bh + 1.8, 0), roofColor, false))
		fadePart(block(houseFolder, "Door", Vector3.new(1.6, 3, 0.2), face * CFrame.new(0, 1.5, -bd / 2 - 0.05), BrickColor.new("Dark orange").Color, false))
	end
	for _, v in map.villages do
		local count = range(rng, WORLD.HousesPerVillage)
		for i = 1, count do
			local a = (i / count) * 2 * math.pi + rng:NextNumber(-0.2, 0.2)
			local dist = rng:NextNumber(20, 30)
			house(v.x + math.cos(a) * dist, v.z + math.sin(a) * dist, v.x, v.z, 1)
		end
	end

	-- Cities: two rings of bigger houses, a stone keep and a flag in the middle.
	local cityFolder = Instance.new("Folder")
	cityFolder.Name = "Cities"
	cityFolder.Parent = root
	for _, city in map.cities do
		local r = city.radius
		for ring, frac in { 0.45, 0.8 } do
			local count = math.round(city.cells * (if ring == 1 then 1 else 1.8))
			for i = 1, count do
				local a = (i / count) * 2 * math.pi + rng:NextNumber(-0.12, 0.12) + ring * 0.3
				local dist = r * frac + rng:NextNumber(-3, 3)
				house(city.x + math.cos(a) * dist, city.z + math.sin(a) * dist, city.x, city.z, 1.25)
			end
		end
		local stone = BrickColor.new("Medium stone grey").Color
		fadePart(block(cityFolder, "Keep", Vector3.new(12, 14, 12), CFrame.new(city.x, 7, city.z), stone, false))
		fadePart(block(cityFolder, "Keep", Vector3.new(14, 1.5, 14), CFrame.new(city.x, 14.75, city.z), stone:Lerp(Color3.new(), 0.15), false))
		for _, c in { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } } do
			fadePart(block(cityFolder, "Keep", Vector3.new(2.5, 2, 2.5), CFrame.new(city.x + c[1] * 5.75, 16.5, city.z + c[2] * 5.75), stone, false))
		end
		local pole = block(cityFolder, "FlagPole", Vector3.new(0.5, 10, 0.5), CFrame.new(city.x, 20.5, city.z), BrickColor.new("Brown").Color, false)
		pole.CanQuery = false
		local flag = block(cityFolder, "CityFlag", Vector3.new(4.5, 2.8, 0.2), CFrame.new(city.x + 2.5, 23.8, city.z), Color3.fromRGB(180, 30, 30), false)
		flag.CanQuery = false
		city.flag = flag
	end

	-- City walls: stone, with merlons along the top and a tower at each
	-- corner. They block necromancers (units are blocked by the grid). Split
	-- into short sections so each fades on its own near your necromancer.
	local wallFolder = Instance.new("Folder")
	wallFolder.Name = "CityWalls"
	wallFolder.Parent = root
	local WALL_H = Config.Cities.WallHeight
	local STONE = BrickColor.new("Medium stone grey").Color
	local DARK_STONE = BrickColor.new("Dark stone grey").Color
	local function wallPart(name: string, size: Vector3, cf: CFrame, color: Color3, collide: boolean)
		local p = block(wallFolder, name, size, cf, color, collide)
		p:SetAttribute("FadeNear", true)
		if not collide then
			p.CanQuery = false
		end
	end
	local MAX_SECTION = 3 -- cells
	for _, r in Grid.greedyRects(isCell(C.CityWall)) do
		local alongX = r.w >= r.h
		local length = if alongX then r.w else r.h
		local start = 0
		while start < length do
			local n = math.min(MAX_SECTION, length - start)
			local sub: Grid.Rect = if alongX
				then { cx = r.cx + start, cz = r.cz, w = n, h = r.h }
				else { cx = r.cx, cz = r.cz + start, w = r.w, h = n }
			local x, z, w, h = rectArea(sub)
			wallPart("CityWall", Vector3.new(w, WALL_H, h), CFrame.new(x, WALL_H / 2, z), shade(rng, STONE, 0.03), true)
			-- One merlon per cell along the top.
			for i = 0, n - 1 do
				local mx = if alongX then x - w / 2 + (i + 0.5) * CELL else x
				local mz = if alongX then z else z - h / 2 + (i + 0.5) * CELL
				local size = if alongX then Vector3.new(3.5, 1.6, h - 1) else Vector3.new(w - 1, 1.6, 3.5)
				wallPart("Merlon", size, CFrame.new(mx, WALL_H + 0.8, mz), STONE, false)
			end
			start += n
		end
	end
	for _, city in map.cities do
		if TIERS[city.tier].Walls ~= "none" then
			local half = (city.cells + 0.5) * CELL
			for _, c in { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } } do
				local tx, tz = city.x + c[1] * half - c[1] * CELL / 2, city.z + c[2] * half - c[2] * CELL / 2
				wallPart("WallTower", Vector3.new(CELL + 3, WALL_H + 5, CELL + 3), CFrame.new(tx, (WALL_H + 5) / 2, tz), DARK_STONE, true)
				wallPart("WallTowerTop", Vector3.new(CELL + 4.5, 1.2, CELL + 4.5), CFrame.new(tx, WALL_H + 5.6, tz), STONE, false)
			end
		end
	end

	-- Mountains: stepped stacks, snowy on the highest step.
	local mountainFolder = Instance.new("Folder")
	mountainFolder.Name = "Mountains"
	mountainFolder.Parent = root
	local STEP = 4
	for level = 1, 4 do
		for _, r in Grid.greedyRects(function(cx, cz)
			return Grid.get(cells, cx, cz) == C.Mountain and buffer.readu8(map.heights, Grid.offset(cx, cz)) >= level
		end) do
			local x, z, w, h = rectArea(r)
			local color = if level == 4 then SNOW else shade(rng, ROCK[(level % 2) + 1], 0.05)
			block(mountainFolder, "Rock", Vector3.new(w, STEP, h), CFrame.new(x, (level - 0.5) * STEP, z), color, true)
		end
	end

	-- Forests: darker floor, and trees with no collision.
	local forestFolder = Instance.new("Folder")
	forestFolder.Name = "Forests"
	forestFolder.Parent = root
	for _, r in Grid.greedyRects(isCell(C.Forest)) do
		local x, z, w, h = rectArea(r)
		block(forestFolder, "Floor", Vector3.new(w, 0.06, h), CFrame.new(x, 0.03, z), shade(rng, FOREST_FLOOR, 0.04), false)
	end
	for cz = 1, SIZE do
		for cx = 1, SIZE do
			if Grid.get(cells, cx, cz) == C.Forest and rng:NextNumber() < 0.55 then
				local wx, wz = Grid.cellToWorld(cx, cz)
				wx += rng:NextNumber(-2.5, 2.5)
				wz += rng:NextNumber(-2.5, 2.5)
				local trunkH = rng:NextNumber(3.5, 5)
				local leaf = rng:NextNumber(5, 7.5)
				local trunk = block(forestFolder, "Trunk", Vector3.new(1.2, trunkH, 1.2), CFrame.new(wx, trunkH / 2, wz), shade(rng, TRUNK, 0.06), false)
				trunk.CastShadow = false
				trunk.CanQuery = false
				local leaves = block(
					forestFolder,
					"Leaves",
					Vector3.new(leaf, leaf * 0.8, leaf),
					CFrame.new(wx, trunkH + leaf * 0.4, wz) * CFrame.Angles(0, rng:NextNumber(0, math.pi / 2), 0),
					shade(rng, LEAVES[rng:NextInteger(1, #LEAVES)], 0.05),
					false
				)
				leaves.CanQuery = false
			end
		end
	end

	-- Invisible map edge.
	local edge = Instance.new("Folder")
	edge.Name = "Edge"
	edge.Parent = root
	for _, e in { { HALF + 2, 0, 4, SIZE * CELL + 8 }, { -HALF - 2, 0, 4, SIZE * CELL + 8 }, { 0, HALF + 2, SIZE * CELL + 8, 4 }, { 0, -HALF - 2, SIZE * CELL + 8, 4 } } do
		local wall = block(edge, "Edge", Vector3.new(e[3], 40, e[4]), CFrame.new(e[1], 20, e[2]), Color3.new(), true)
		wall.Transparency = 1
	end

	root.Parent = workspace
end

-- Queries -------------------------------------------------------------------------------

function MapGen.isWalkable(map: Map, x: number, z: number): boolean
	return Grid.isWalkableType(Grid.getAt(map.cells, x, z))
end

function MapGen.forestAt(map: Map, x: number, z: number): number
	return Grid.forestIdAt(map.forestIds, x, z)
end

-- A random point on open grass, as far as practical from `avoid` points.
function MapGen.findSpawn(map: Map, avoid: { Vector3 }, minDist: number): Vector3
	local rng = Random.new()
	local best: Vector3? = nil
	local bestScore = -1
	for _ = 1, 120 do
		local cx, cz = rng:NextInteger(8, SIZE - 8), rng:NextInteger(8, SIZE - 8)
		if Grid.get(map.cells, cx, cz) == C.Grass then
			local x, z = Grid.cellToWorld(cx, cz)
			local nearest = math.huge
			for _, p in avoid do
				nearest = math.min(nearest, math.sqrt((p.X - x) ^ 2 + (p.Z - z) ^ 2))
			end
			if nearest >= minDist then
				return Vector3.new(x, 3, z)
			end
			if nearest > bestScore then
				bestScore, best = nearest, Vector3.new(x, 3, z)
			end
		end
	end
	return best or Vector3.new(0, 3, 0)
end

return MapGen
