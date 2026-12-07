--!strict
-- Stress test: fake necromancers (data only) wandering near the origin, each
-- with a full army. Count set by Config.Debug.FakePlayers (0 to disable).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local Units = require(script.Parent.Units)
local ArmyService = require(script.Parent.ArmyService)

local DEBUG = Config.Debug

type Fake = { owner: Units.Owner, wx: number, wz: number }

local TestArmies = {}

local fakes: { Fake } = {}

local function randomPoint(): (number, number)
	for _ = 1, 50 do
		local a = math.random() * 2 * math.pi
		local r = math.sqrt(math.random()) * DEBUG.FakeWanderRadius
		local x, z = math.cos(a) * r, math.sin(a) * r
		if Units.isWalkable(x, z) then
			return x, z
		end
	end
	return 0, 0
end

function TestArmies.start()
	for _ = 1, DEBUG.FakePlayers do
		local x, z = randomPoint()
		local owner = ArmyService.createOwner(nil, x, z)
		for _ = 1, DEBUG.FakeArmySize do
			ArmyService.summon(owner, Snapshot.Kind.Zombie)
		end
		local wx, wz = randomPoint()
		table.insert(fakes, { owner = owner, wx = wx, wz = wz })
	end
end

function TestArmies.step(dt: number)
	local speed = Config.Player.WalkSpeed
	for _, fake in fakes do
		local owner = fake.owner
		local dx, dz = fake.wx - owner.x, fake.wz - owner.z
		local dist = math.sqrt(dx * dx + dz * dz)
		if dist < 2 then
			fake.wx, fake.wz = randomPoint()
		else
			local step = math.min(speed * dt, dist)
			local nx, nz = Units.blockTerrain(owner.x, owner.z, owner.x + dx / dist * step, owner.z + dz / dist * step)
			if nx == owner.x and nz == owner.z then
				fake.wx, fake.wz = randomPoint() -- stuck against terrain: pick somewhere else
			end
			owner.x, owner.z = nx, nz
		end
	end
end

return TestArmies
