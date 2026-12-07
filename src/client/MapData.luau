--!strict
-- The map grid, fetched from the server once on join. Forest ids are
-- computed locally from the grid with the same deterministic labelling the
-- server uses.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Grid = require(ReplicatedStorage.Shared.Grid)

local MapData = {}

local cells: buffer? = nil
local forestIds: buffer? = nil
local readyCallbacks: { () -> () } = {}

function MapData.isReady(): boolean
	return cells ~= nil
end

function MapData.getCells(): buffer?
	return cells
end

-- Calls fn once the map has loaded (immediately if it already has).
function MapData.onReady(fn: () -> ())
	if cells then
		task.spawn(fn)
	else
		table.insert(readyCallbacks, fn)
	end
end

function MapData.cellAt(x: number, z: number): number
	if not cells then
		return Grid.Cell.Grass
	end
	return Grid.getAt(cells, x, z)
end

function MapData.isWalkable(x: number, z: number): boolean
	return Grid.isWalkableType(MapData.cellAt(x, z))
end

function MapData.forestAt(x: number, z: number): number
	if not forestIds then
		return 0
	end
	return Grid.forestIdAt(forestIds, x, z)
end

function MapData.start()
	task.spawn(function()
		local getMap = ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("GetMap") :: RemoteFunction
		local result
		for _ = 1, 5 do
			local ok, value = pcall(function()
				return getMap:InvokeServer()
			end)
			if ok and typeof(value) == "buffer" then
				result = value
				break
			end
			task.wait(1)
		end
		if not result then
			warn("MapData: could not load the map")
			return
		end
		cells = result
		forestIds = Grid.labelForests(result)
		for _, fn in readyCallbacks do
			task.spawn(fn)
		end
		table.clear(readyCallbacks)
	end)
end

return MapData
