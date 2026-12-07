--!strict
-- The map grid: GridSize x GridSize cells of CellSize studs, centred on the
-- world origin. North is -Z. Cells are stored one byte each in a buffer, so
-- the server can send the whole map to clients in one go.
--
-- Shared by the server (terrain checks, spawning, building the world,
-- forest hiding) and the client (map screen, hiding players in forests).

local Config = require(script.Parent.Config)

local CELL = Config.World.CellSize
local SIZE = Config.World.GridSize
local HALF_EXTENT = CELL * SIZE / 2

local Grid = {}

Grid.Cell = table.freeze({
	Grass = 0,
	Forest = 1,
	Water = 2,
	Mountain = 3,
	Village = 4,
	Bridge = 5,
	CityWall = 6, -- blocks everyone
})

local C = Grid.Cell

Grid.CellSize = CELL
Grid.Size = SIZE
Grid.HalfExtent = HALF_EXTENT

local WALKABLE = {
	[C.Grass] = true,
	[C.Forest] = true,
	[C.Village] = true,
	[C.Bridge] = true,
}

function Grid.isWalkableType(cell: number): boolean
	return WALKABLE[cell] == true
end

-- Coordinates ---------------------------------------------------------------------

-- World position -> 1-based cell coordinates (may be out of range).
function Grid.worldToCell(x: number, z: number): (number, number)
	return math.floor((x + HALF_EXTENT) / CELL) + 1, math.floor((z + HALF_EXTENT) / CELL) + 1
end

-- 1-based cell coordinates -> world position of the cell centre (x, z).
function Grid.cellToWorld(cx: number, cz: number): (number, number)
	return (cx - 0.5) * CELL - HALF_EXTENT, (cz - 0.5) * CELL - HALF_EXTENT
end

function Grid.inBounds(cx: number, cz: number): boolean
	return cx >= 1 and cx <= SIZE and cz >= 1 and cz <= SIZE
end

-- 0-based byte offset of a cell in a grid buffer.
function Grid.offset(cx: number, cz: number): number
	return (cz - 1) * SIZE + (cx - 1)
end

-- Cell buffers ------------------------------------------------------------------------

function Grid.new(): buffer
	return buffer.create(SIZE * SIZE) -- all Grass (0)
end

function Grid.get(cells: buffer, cx: number, cz: number): number
	if cx < 1 or cx > SIZE or cz < 1 or cz > SIZE then
		return C.Mountain -- off the map counts as blocked
	end
	return buffer.readu8(cells, (cz - 1) * SIZE + (cx - 1))
end

function Grid.set(cells: buffer, cx: number, cz: number, cell: number)
	if cx >= 1 and cx <= SIZE and cz >= 1 and cz <= SIZE then
		buffer.writeu8(cells, (cz - 1) * SIZE + (cx - 1), cell)
	end
end

function Grid.getAt(cells: buffer, x: number, z: number): number
	local cx, cz = Grid.worldToCell(x, z)
	return Grid.get(cells, cx, cz)
end

-- Forests ---------------------------------------------------------------------------------

-- Labels connected forest regions (4-neighbour). Returns a u16 buffer of
-- forest ids per cell (0 = not forest) and the number of forests.
-- Deterministic, so server and client get the same ids from the same grid.
function Grid.labelForests(cells: buffer): (buffer, number)
	local ids = buffer.create(SIZE * SIZE * 2)
	local count = 0
	local stack: { number } = {}
	for start = 0, SIZE * SIZE - 1 do
		if buffer.readu8(cells, start) == C.Forest and buffer.readu16(ids, start * 2) == 0 then
			count += 1
			buffer.writeu16(ids, start * 2, count)
			table.clear(stack)
			table.insert(stack, start)
			while #stack > 0 do
				local i = table.remove(stack) :: number
				local cx, cz = i % SIZE, i // SIZE
				local function visit(nx: number, nz: number)
					if nx < 0 or nx >= SIZE or nz < 0 or nz >= SIZE then
						return
					end
					local j = nz * SIZE + nx
					if buffer.readu8(cells, j) == C.Forest and buffer.readu16(ids, j * 2) == 0 then
						buffer.writeu16(ids, j * 2, count)
						table.insert(stack, j)
					end
				end
				visit(cx + 1, cz)
				visit(cx - 1, cz)
				visit(cx, cz + 1)
				visit(cx, cz - 1)
			end
		end
	end
	return ids, count
end

function Grid.forestIdAt(forestIds: buffer, x: number, z: number): number
	local cx, cz = Grid.worldToCell(x, z)
	if not Grid.inBounds(cx, cz) then
		return 0
	end
	return buffer.readu16(forestIds, Grid.offset(cx, cz) * 2)
end

-- Greedy meshing ------------------------------------------------------------------------

export type Rect = { cx: number, cz: number, w: number, h: number } -- 1-based origin, size in cells

-- Merges cells that pass `test` into as few rectangles as practical.
function Grid.greedyRects(test: (cx: number, cz: number) -> boolean): { Rect }
	local used = buffer.create(SIZE * SIZE)
	local rects: { Rect } = {}
	for cz = 1, SIZE do
		for cx = 1, SIZE do
			local o = Grid.offset(cx, cz)
			if buffer.readu8(used, o) == 0 and test(cx, cz) then
				-- Grow right.
				local w = 1
				while
					cx + w <= SIZE
					and buffer.readu8(used, Grid.offset(cx + w, cz)) == 0
					and test(cx + w, cz)
				do
					w += 1
				end
				-- Grow down while the whole row matches.
				local h = 1
				while cz + h <= SIZE do
					local ok = true
					for x = cx, cx + w - 1 do
						if buffer.readu8(used, Grid.offset(x, cz + h)) ~= 0 or not test(x, cz + h) then
							ok = false
							break
						end
					end
					if not ok then
						break
					end
					h += 1
				end
				for z = cz, cz + h - 1 do
					for x = cx, cx + w - 1 do
						buffer.writeu8(used, Grid.offset(x, z), 1)
					end
				end
				table.insert(rects, { cx = cx, cz = cz, w = w, h = h })
			end
		end
	end
	return rects
end

return Grid
