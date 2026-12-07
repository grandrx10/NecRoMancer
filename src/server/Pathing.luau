--!strict
-- Flow fields so armies can find their way around rivers and mountains.
--
-- Each army gets a breadth-first distance field over the grid around its
-- centre (the necromancer, or the commanded spot), rebuilt when the centre
-- moves to another cell (at most twice a second). A unit whose straight path
-- is blocked walks downhill on the field instead.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Grid = require(ReplicatedStorage.Shared.Grid)

local RADIUS = 40 -- cells (320 studs) around the centre
local W = RADIUS * 2 + 1
local UNKNOWN = 65535
local REBUILD_INTERVAL = 0.5

type Field = {
	cx: number, -- centre cell
	cz: number,
	dist: buffer, -- u16 per window cell
	builtAt: number,
}

local Pathing = {}

local cells: buffer? = nil
local fields: { [any]: Field } = {}

function Pathing.setCells(grid: buffer)
	cells = grid
end

local function walkable(cx: number, cz: number): boolean
	return cells == nil or Grid.isWalkableType(Grid.get(cells :: buffer, cx, cz))
end

local function index(f: Field, cx: number, cz: number): number?
	local lx, lz = cx - f.cx + RADIUS, cz - f.cz + RADIUS
	if lx < 0 or lx >= W or lz < 0 or lz >= W then
		return nil
	end
	return lz * W + lx
end

local queue = buffer.create(W * W * 4)

local function build(f: Field)
	buffer.fill(f.dist, 0, 255)
	local head, tail = 0, 0
	local start = index(f, f.cx, f.cz) :: number
	buffer.writeu16(f.dist, start * 2, 0)
	buffer.writeu32(queue, tail * 4, start)
	tail += 1
	while head < tail do
		local i = buffer.readu32(queue, head * 4)
		head += 1
		local d = buffer.readu16(f.dist, i * 2)
		local lx, lz = i % W, i // W
		for k = 1, 4 do
			local nx = lx + (if k == 1 then 1 elseif k == 2 then -1 else 0)
			local nz = lz + (if k == 3 then 1 elseif k == 4 then -1 else 0)
			if nx >= 0 and nx < W and nz >= 0 and nz < W then
				local j = nz * W + nx
				if buffer.readu16(f.dist, j * 2) == UNKNOWN and walkable(f.cx - RADIUS + nx, f.cz - RADIUS + nz) then
					buffer.writeu16(f.dist, j * 2, d + 1)
					buffer.writeu32(queue, tail * 4, j)
					tail += 1
				end
			end
		end
	end
end

-- The distance field for `key` (an army) centred near (x, z).
function Pathing.getField(key: any, x: number, z: number, now: number): Field
	local cx, cz = Grid.worldToCell(x, z)
	local f = fields[key]
	if f and ((f.cx == cx and f.cz == cz) or now - f.builtAt < REBUILD_INTERVAL) then
		return f
	end
	if not f then
		f = { cx = cx, cz = cz, dist = buffer.create(W * W * 2), builtAt = now }
		fields[key] = f
	end
	local field = f :: Field
	field.cx, field.cz, field.builtAt = cx, cz, now
	build(field)
	return field
end

function Pathing.forget(key: any)
	fields[key] = nil
end

local function distAt(f: Field, cx: number, cz: number): number
	local i = index(f, cx, cz)
	if not i then
		return UNKNOWN
	end
	return buffer.readu16(f.dist, i * 2)
end

-- Unit direction (dx, dz) downhill on the field from (x, z), or nil if the
-- point is off the field or already at the centre.
function Pathing.direction(f: Field, x: number, z: number): (number?, number)
	local cx, cz = Grid.worldToCell(x, z)
	local here = distAt(f, cx, cz)
	if here == 0 then
		return nil, 0
	end
	local bestD, bx, bz = here, 0, 0
	for dz = -1, 1 do
		for dx = -1, 1 do
			if dx ~= 0 or dz ~= 0 then
				-- No cutting corners past blocked cells.
				if dx ~= 0 and dz ~= 0 and (distAt(f, cx + dx, cz) == UNKNOWN or distAt(f, cx, cz + dz) == UNKNOWN) then
					continue
				end
				local d = distAt(f, cx + dx, cz + dz)
				if d < bestD then
					bestD, bx, bz = d, dx, dz
				end
			end
		end
	end
	if bx == 0 and bz == 0 then
		return nil, 0
	end
	-- Head for the middle of the chosen neighbour cell.
	local tx, tz = Grid.cellToWorld(cx + bx, cz + bz)
	local ox, oz = tx - x, tz - z
	local len = math.sqrt(ox * ox + oz * oz)
	if len < 1e-3 then
		return nil, 0
	end
	return ox / len, oz / len
end

return Pathing
