--!strict
-- Damage, kills, the necromancer's bump attack, unit targeting and attacks,
-- and projectiles.
--
-- Bumps are detected on the client (against what the player actually sees)
-- and validated here: the target must be hostile, alive and within
-- BumpMaxDistance of the server's positions, and the necromancer's attack
-- must be off cooldown (one hit per BumpCooldown, on one target).
--
-- Status effects: burning units and necromancers take damage over time;
-- slowed ones move at Config.Army.SlowFactor speed.
--
-- Projectiles are simulated here; clients only draw them from shot events.
-- A shot is aimed where its target will be when it lands (leading by the
-- target's current velocity), so only a target that changes course dodges it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local Shots = require(ReplicatedStorage.Shared.Shots)
local Units = require(script.Parent.Units)
local ArmyService = require(script.Parent.ArmyService)
local NpcService = require(script.Parent.NpcService)
local ProgressionService = require(script.Parent.ProgressionService)

type Owner = Units.Owner
type Unit = Units.Unit

local PLAYER = Config.Player
local ARMY = Config.Army
local PROJ = Config.Projectiles
local Kind = Snapshot.Kind

local TARGET_UNIT = 0
local TARGET_PLAYER = 1

local CombatService = {}

-- Shots fired this tick, sent to clients by VisibilityService.
CombatService.shots = {} :: { Shots.Shot }

-- os.clock() of each necromancer's last accepted bump.
local lastBump: { [Player]: number } = {}

-- Shot kind fired by each shooting unit kind.
local SHOT_KIND: { [number]: number } = {
	[Kind.Archer] = Shots.Kind.Arrow,
	[Kind.Tower] = Shots.Kind.Arrow,
	[Kind.FlameArcher] = Shots.Kind.FlameArrow,
	[Kind.IceArcher] = Shots.Kind.IceArrow,
	[Kind.Wizard] = Shots.Kind.Fireball,
	[Kind.IceWizard] = Shots.Kind.IceBolt,
	[Kind.Catapult] = Shots.Kind.Boulder,
}

-- Damage ------------------------------------------------------------------------

local function updateWallLook(unit: Unit)
	local part = unit.part
	if not part then
		return
	end
	local base = part:GetAttribute("BaseColor")
	if typeof(base) == "Color3" then
		-- Darken as it takes damage.
		part.Color = base:Lerp(Color3.new(0.15, 0.12, 0.1), 1 - unit.hp / unit.maxHp)
	end
end

-- `quiet`: villagers don't flee from it (burn ticks).
function CombatService.damageUnit(unit: Unit, amount: number, attacker: Owner?, fromX: number, fromZ: number, quiet: boolean?)
	if not Units.isAlive(unit) then
		return
	end
	unit.hp -= amount
	if unit.kind == Kind.Villager and not quiet then
		NpcService.onHit(unit, fromX, fromZ)
	elseif unit.kind == Kind.Wall then
		updateWallLook(unit)
	end
	if unit.hp <= 0 then
		Units.kill(unit)
		if unit.kind == Kind.Villager then
			NpcService.onDeath(unit)
		end
		if attacker then
			ProgressionService.onUnitKill(attacker, unit)
		end
	end
end

-- Spawn protection -----------------------------------------------------------------

local protectedUntil: { [Player]: number } = {}

local function endProtection(player: Player)
	protectedUntil[player] = nil
	local character = player.Character
	local field = character and character:FindFirstChild("SpawnProtection")
	if field then
		field:Destroy()
	end
end

-- Makes a necromancer immune for `seconds`, shown as a force field. Ends early
-- if they attack.
function CombatService.protect(player: Player, character: Model, seconds: number)
	protectedUntil[player] = os.clock() + seconds
	local field = Instance.new("ForceField")
	field.Name = "SpawnProtection"
	field.Visible = true
	field.Parent = character
	task.delay(seconds, function()
		if protectedUntil[player] and os.clock() >= protectedUntil[player] - 0.05 then
			endProtection(player)
		end
	end)
end

local function isProtected(player: Player): boolean
	local t = protectedUntil[player]
	return t ~= nil and os.clock() < t
end

function CombatService.damagePlayer(target: Player, amount: number, attacker: Owner?)
	local character = target.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 or isProtected(target) then
		return
	end
	humanoid:TakeDamage(amount)
	if humanoid.Health <= 0 and attacker then
		ProgressionService.onPlayerKill(attacker, target)
	end
end

local function getRoot(player: Player): BasePart?
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- Bump attack -------------------------------------------------------------------

local function onBump(player: Player, targetType: unknown, targetId: unknown)
	if typeof(targetType) ~= "number" or typeof(targetId) ~= "number" then
		return
	end
	local owner = ArmyService.getOwner(player)
	local root = getRoot(player)
	if not (owner and owner.active and root) then
		return
	end

	local now = os.clock()
	local last = lastBump[player]
	-- A little slack for network jitter; the client waits the full cooldown.
	if last and now - last < PLAYER.BumpCooldown - 0.1 then
		return
	end
	local p = root.Position
	local maxD2 = PLAYER.BumpMaxDistance * PLAYER.BumpMaxDistance

	if targetType == TARGET_UNIT then
		local unit = Units.byId[targetId]
		if not unit or not Units.isAlive(unit) or unit.owner == owner then
			return
		end
		local cx, cz = Units.closestPoint(unit, p.X, p.Z)
		local extra = if unit.kind == Kind.Tower then Config.Units.Tower.Radius else 0
		local max = PLAYER.BumpMaxDistance + extra
		if (p.X - cx) ^ 2 + (p.Z - cz) ^ 2 > max * max then
			return
		end
		lastBump[player] = now
		if protectedUntil[player] then
			endProtection(player) -- attacking ends spawn protection
		end
		CombatService.damageUnit(unit, PLAYER.BumpDamage, owner, p.X, p.Z)
	elseif targetType == TARGET_PLAYER then
		local target = Players:GetPlayerByUserId(targetId)
		if not target or target == player then
			return
		end
		local targetRoot = getRoot(target)
		if not targetRoot then
			return
		end
		local t = targetRoot.Position
		if (p.X - t.X) ^ 2 + (p.Z - t.Z) ^ 2 > maxD2 then
			return
		end
		lastBump[player] = now
		if protectedUntil[player] then
			endProtection(player)
		end
		CombatService.damagePlayer(target, PLAYER.BumpDamage, owner)
	end
end

-- Status effects -------------------------------------------------------------------

type PlayerEffect = { slowUntil: number, burnUntil: number, burnDps: number, burnBy: Owner? }

local playerEffects: { [Player]: PlayerEffect } = {}

local function effectsOf(player: Player): PlayerEffect
	local e = playerEffects[player]
	if not e then
		e = { slowUntil = 0, burnUntil = 0, burnDps = 0, burnBy = nil }
		playerEffects[player] = e
	end
	return e :: PlayerEffect
end

-- Sets `total` damage burning over `seconds` (replacing any current burn).
local function igniteUnit(unit: Unit, total: number, seconds: number, by: Owner)
	if not Units.isAlive(unit) then
		return
	end
	unit.burnUntil = os.clock() + seconds
	unit.burnDps = total / seconds
	unit.burnBy = by
end

local function slowUnit(unit: Unit, seconds: number)
	if Units.isAlive(unit) and not ArmyService.isStationary(unit.kind) then
		unit.slowUntil = math.max(unit.slowUntil, os.clock() + seconds)
	end
end

local function ignitePlayer(player: Player, total: number, seconds: number, by: Owner)
	local e = effectsOf(player)
	e.burnUntil = os.clock() + seconds
	e.burnDps = total / seconds
	e.burnBy = by
end

local function slowPlayer(player: Player, seconds: number)
	local e = effectsOf(player)
	e.slowUntil = math.max(e.slowUntil, os.clock() + seconds)
end

-- Burn damage, and necromancer walk speed, once per tick.
local function stepEffects(dt: number, now: number)
	for _, unit in Units.list do
		if unit.burnUntil > 0 and unit.deadAt == 0 then
			if now >= unit.burnUntil + dt / 2 then
				unit.burnUntil, unit.burnBy = 0, nil
			else
				CombatService.damageUnit(unit, unit.burnDps * dt, unit.burnBy, unit.x, unit.z, true)
			end
		end
	end
	for player, e in playerEffects do
		if player.Parent == nil then
			playerEffects[player] = nil
			continue
		end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			humanoid.WalkSpeed = PLAYER.WalkSpeed * (if now < e.slowUntil then ARMY.SlowFactor else 1)
			if e.burnUntil > 0 then
				if now >= e.burnUntil + dt / 2 then
					e.burnUntil, e.burnBy = 0, nil
				else
					CombatService.damagePlayer(player, e.burnDps * dt, e.burnBy)
				end
			end
		end
		if now >= e.slowUntil and e.burnUntil == 0 then
			playerEffects[player] = nil -- walk speed was restored above
		end
	end
end

-- Projectiles ---------------------------------------------------------------------

type Projectile = {
	owner: Owner,
	shooterId: number,
	target: Unit?,
	targetPlayer: Player?,
	ix: number, -- impact point
	iz: number,
	arriveAt: number,
	damage: number, -- dealt on impact (0 for burning shots)
	burn: number, -- total burn damage (0 = none)
	burnTime: number,
	slowTime: number, -- 0 = doesn't slow
	splash: number, -- 0 = single target
}

local projectiles: { Projectile } = {}

type PlayerTarget = { player: Player, owner: Owner?, x: number, z: number, vx: number, vz: number }

local playerTargets: { PlayerTarget } = {}
local candidates: { Unit } = {}

local function findPlayerTarget(player: Player): PlayerTarget?
	for _, pt in playerTargets do
		if pt.player == player then
			return pt
		end
	end
	return nil
end

-- Current velocity of a unit's target (to aim ahead of it).
local function targetVelocity(unit: Unit): (number, number)
	if unit.target then
		local t = unit.target :: Unit
		return t.vx, t.vz
	elseif unit.targetPlayer then
		local pt = findPlayerTarget(unit.targetPlayer :: Player)
		if pt then
			return pt.vx, pt.vz
		end
	end
	return 0, 0
end

local function fire(unit: Unit, owner: Owner, tx: number, tz: number, stats: any, splash: number)
	-- Lead the target: aim where it will be when the shot lands. Two passes
	-- refine the flight time; half a tick is added because landings are
	-- checked on the next server tick.
	local vx, vz = targetVelocity(unit)
	local lead = PROJ.LeadFactor
	local ax, az = tx, tz
	for _ = 1, 2 do
		local dist = math.sqrt((ax - unit.x) ^ 2 + (az - unit.z) ^ 2)
		local t = dist / stats.ProjectileSpeed + 0.5 / Config.Sim.TickRate
		ax, az = tx + vx * t * lead, tz + vz * t * lead
	end
	tx, tz = ax, az
	local dist = math.sqrt((tx - unit.x) ^ 2 + (tz - unit.z) ^ 2)
	local flight = dist / stats.ProjectileSpeed
	table.insert(projectiles, {
		owner = owner,
		shooterId = unit.id,
		target = unit.target,
		targetPlayer = unit.targetPlayer,
		ix = tx,
		iz = tz,
		arriveAt = os.clock() + flight,
		damage = if stats.BurnTime then 0 else stats.Damage * owner.mods.damage,
		burn = if stats.BurnTime then stats.Damage * owner.mods.damage else 0,
		burnTime = stats.BurnTime or 0,
		slowTime = if stats.Slow then stats.SlowTime else 0,
		splash = splash,
	})
	table.insert(CombatService.shots, {
		shooterId = unit.id,
		kind = SHOT_KIND[unit.kind] or Shots.Kind.Arrow,
		fromX = unit.x,
		fromZ = unit.z,
		toX = tx,
		toZ = tz,
		flight = flight,
	})
end

-- A projectile's damage and effects on one unit / necromancer.
local function hitUnit(p: Projectile, unit: Unit)
	if p.damage > 0 then
		CombatService.damageUnit(unit, p.damage, p.owner, p.ix, p.iz)
	end
	if p.burn > 0 then
		igniteUnit(unit, p.burn, p.burnTime, p.owner)
		if unit.kind == Kind.Villager then
			NpcService.onHit(unit, p.ix, p.iz)
		end
	end
	if p.slowTime > 0 then
		slowUnit(unit, p.slowTime)
	end
end

local function hitPlayer(p: Projectile, player: Player)
	if p.damage > 0 then
		CombatService.damagePlayer(player, p.damage, p.owner)
	end
	if p.burn > 0 then
		ignitePlayer(player, p.burn, p.burnTime, p.owner)
	end
	if p.slowTime > 0 then
		slowPlayer(player, p.slowTime)
	end
end

local function landSplash(p: Projectile)
	local r2 = p.splash * p.splash
	local hit: { [Unit]: boolean } = {}
	for _, other in Units.query(p.ix, p.iz, p.splash, candidates) do
		if other.owner ~= p.owner and other.deadAt == 0 and not hit[other] and not (p.owner.npc and other.kind == Kind.Villager) then
			local cx, cz = Units.closestPoint(other, p.ix, p.iz)
			if (cx - p.ix) ^ 2 + (cz - p.iz) ^ 2 <= r2 then
				hit[other] = true
			end
		end
	end
	for other in hit do
		hitUnit(p, other)
	end
	for _, pt in playerTargets do
		if pt.owner ~= p.owner and (pt.x - p.ix) ^ 2 + (pt.z - p.iz) ^ 2 <= r2 then
			hitPlayer(p, pt.player)
		end
	end
end

local function landSingle(p: Projectile)
	local hitR = PROJ.HitRadius
	if p.target then
		local t = p.target :: Unit
		if Units.isAlive(t) then
			local cx, cz = Units.closestPoint(t, p.ix, p.iz)
			local r = hitR + (if t.kind == Kind.Tower then Config.Units.Tower.Radius else 0)
			if (cx - p.ix) ^ 2 + (cz - p.iz) ^ 2 <= r * r then
				hitUnit(p, t)
			end
		end
	elseif p.targetPlayer then
		local pt = findPlayerTarget(p.targetPlayer :: Player)
		local r = hitR + ARMY.PlayerHitRadius
		if pt and (pt.x - p.ix) ^ 2 + (pt.z - p.iz) ^ 2 <= r * r then
			hitPlayer(p, pt.player)
		end
	end
end

local function stepProjectiles(now: number)
	for i = #projectiles, 1, -1 do
		local p = projectiles[i]
		if now >= p.arriveAt then
			projectiles[i] = projectiles[#projectiles]
			projectiles[#projectiles] = nil
			if p.splash > 0 then
				landSplash(p)
			else
				landSingle(p)
			end
		end
	end
end

-- Unit AI: targeting and attacks ------------------------------------------------
--
-- No command: each unit attacks the nearest hostile within AggroRadius of
-- itself (ranged units: within their range). Guard / cursor: hostiles near the
-- commanded spot. A unit farther than LeashRadius from its centre (the
-- necromancer, or the commanded spot) drops its target and returns until
-- within ReturnRadius. Towers never move and shoot anything in range.

local LEASH2 = ARMY.LeashRadius * ARMY.LeashRadius
local RETURN2 = ARMY.ReturnRadius * ARMY.ReturnRadius

local function clearTarget(unit: Unit)
	unit.target, unit.targetPlayer, unit.hasTarget, unit.inRange = nil, nil, false, false
	unit.chargeUntil = 0
end

-- Nearest hostile (to the unit) within `radius` of (sx, sz).
local function acquire(unit: Unit, owner: Owner, sx: number, sz: number, radius: number)
	local r2 = radius * radius
	local bestD2 = math.huge
	local bestUnit: Unit? = nil
	local bestPlayer: Player? = nil

	for _, other in Units.query(sx, sz, radius, candidates) do
		-- Soldiers protect villagers rather than attack them.
		if other.owner ~= owner and other.deadAt == 0 and not (owner.npc and other.kind == Kind.Villager) then
			local cx, cz = Units.closestPoint(other, unit.x, unit.z)
			local ox, oz = cx - sx, cz - sz
			if ox * ox + oz * oz <= r2 then
				local dx, dz = cx - unit.x, cz - unit.z
				local d2 = dx * dx + dz * dz
				if d2 < bestD2 then
					bestD2, bestUnit, bestPlayer = d2, other, nil
				end
			end
		end
	end
	for _, pt in playerTargets do
		if pt.owner ~= owner then
			local ox, oz = pt.x - sx, pt.z - sz
			if ox * ox + oz * oz <= r2 then
				local dx, dz = pt.x - unit.x, pt.z - unit.z
				local d2 = dx * dx + dz * dz
				if d2 < bestD2 then
					bestD2, bestUnit, bestPlayer = d2, nil, pt.player
				end
			end
		end
	end

	unit.target, unit.targetPlayer = bestUnit, bestPlayer
	unit.hasTarget = bestUnit ~= nil or bestPlayer ~= nil
	if unit.hasTarget then
		unit.attackTimer = math.max(unit.attackTimer, 0.3) -- brief wind-up on a new target
	end
end

-- Current target position (nearest point for walls) and extra reach, or nil.
local function targetPosition(unit: Unit): (number?, number, number)
	if unit.target then
		local t = unit.target :: Unit
		if Units.isAlive(t) then
			local x, z = Units.closestPoint(t, unit.x, unit.z)
			return x, z, if t.kind == Kind.Tower then Config.Units.Tower.Radius else 0
		end
	elseif unit.targetPlayer then
		local pt = findPlayerTarget(unit.targetPlayer :: Player)
		if pt then
			return pt.x, pt.z, ARMY.PlayerHitRadius
		end
	end
	return nil, 0, 0
end

-- Brute slam ----------------------------------------------------------------------

local knockbackEvent: RemoteEvent
local slamHits: { Unit } = {}

-- Pushes a unit `distance` studs away from (fromX, fromZ), stopping at walls
-- and blocked terrain. Towers and walls don't budge.
local function knockUnit(other: Unit, fromX: number, fromZ: number, distance: number)
	if ArmyService.isStationary(other.kind) or not Units.isAlive(other) then
		return
	end
	local dx, dz = other.x - fromX, other.z - fromZ
	local d = math.sqrt(dx * dx + dz * dz)
	if d < 1e-3 then
		local a = math.random() * 2 * math.pi
		dx, dz, d = math.cos(a), math.sin(a), 1
	end
	dx, dz = dx / d, dz / d
	-- Move in small steps so a shove can't tunnel through a wall.
	local steps = math.ceil(distance)
	for _ = 1, steps do
		local nx, nz = other.x + dx * distance / steps, other.z + dz * distance / steps
		if #Units.walls > 0 then
			nx, nz = Units.resolveWalls(other.x, other.z, nx, nz)
		end
		nx, nz = Units.blockTerrain(other.x, other.z, nx, nz)
		other.x, other.z = Units.clampToMap(nx, nz)
	end
end

local function slam(unit: Unit, owner: Owner, stats: any)
	local radius = stats.SplashRadius
	local r2 = radius * radius
	local damage = stats.Damage * owner.mods.damage
	table.clear(slamHits)
	local seen: { [Unit]: boolean } = {}
	for _, other in Units.query(unit.x, unit.z, radius, candidates) do
		if other.owner ~= owner and other.deadAt == 0 and not seen[other] then
			seen[other] = true
			if owner.npc and other.kind == Kind.Villager then
				continue
			end
			local cx, cz = Units.closestPoint(other, unit.x, unit.z)
			if (cx - unit.x) ^ 2 + (cz - unit.z) ^ 2 <= r2 then
				table.insert(slamHits, other)
			end
		end
	end
	for _, other in slamHits do
		CombatService.damageUnit(other, damage, owner, unit.x, unit.z)
		knockUnit(other, unit.x, unit.z, stats.Knockback)
	end
	for _, pt in playerTargets do
		if pt.owner ~= owner and (pt.x - unit.x) ^ 2 + (pt.z - unit.z) ^ 2 <= r2 then
			CombatService.damagePlayer(pt.player, damage, owner)
			-- Necromancers move on their own client, so the shove is applied there.
			local dx, dz = pt.x - unit.x, pt.z - unit.z
			local d = math.max(math.sqrt(dx * dx + dz * dz), 1e-3)
			knockbackEvent:FireClient(pt.player, dx / d * stats.Knockback * 6, dz / d * stats.Knockback * 6)
		end
	end
	table.insert(CombatService.shots, {
		shooterId = unit.id,
		kind = Shots.Kind.Slam,
		fromX = unit.x,
		fromZ = unit.z,
		toX = unit.x,
		toZ = unit.z,
		flight = 0,
	})
end

local function attack(unit: Unit, owner: Owner, stats: any, tx: number, tz: number, now: number)
	if stats.Charge then
		-- Charge (standing still), then launch a fireball where the target is now.
		if unit.chargeUntil == 0 then
			if unit.attackTimer <= 0 then
				unit.chargeUntil = now + stats.AttackInterval / owner.mods.attackSpeed
			end
		elseif now >= unit.chargeUntil then
			unit.chargeUntil = 0
			unit.attackTimer = 0.3
			fire(unit, owner, tx, tz, stats, stats.SplashRadius)
		end
		return
	end
	if unit.attackTimer > 0 then
		return
	end
	unit.attackTimer = stats.AttackInterval / owner.mods.attackSpeed
	if stats.Knockback then
		slam(unit, owner, stats) -- Brute
	elseif stats.ProjectileSpeed then
		fire(unit, owner, tx, tz, stats, stats.SplashRadius or 0) -- archers, catapult, tower
	elseif unit.target then
		CombatService.damageUnit(unit.target :: Unit, stats.Damage * owner.mods.damage, owner, unit.x, unit.z)
	elseif unit.targetPlayer then
		CombatService.damagePlayer(unit.targetPlayer :: Player, stats.Damage * owner.mods.damage, owner)
	end
end

function CombatService.step(dt: number, tick: number)
	table.clear(CombatService.shots)

	-- Living necromancers this tick.
	table.clear(playerTargets)
	for _, player in Players:GetPlayers() do
		local root = getRoot(player)
		if root then
			local p = root.Position
			local v = root.AssemblyLinearVelocity
			table.insert(playerTargets, {
				player = player,
				owner = ArmyService.getOwner(player),
				x = p.X,
				z = p.Z,
				vx = v.X,
				vz = v.Z,
			})
		end
	end

	local now = os.clock()
	stepEffects(dt, now)
	stepProjectiles(now)

	for _, unit in Units.list do
		local owner = unit.owner
		if not owner or unit.slot == 0 then
			continue
		end

		-- Regeneration: RegenAmount HP every RegenInterval, sooner with stat points.
		if unit.hp < unit.maxHp then
			unit.regenTimer += dt * owner.mods.regen
			if unit.regenTimer >= ARMY.RegenInterval then
				unit.regenTimer -= ARMY.RegenInterval
				unit.hp = math.min(unit.maxHp, unit.hp + ARMY.RegenAmount)
			end
		else
			unit.regenTimer = 0
		end

		if now < unit.riseUntil or unit.kind == Kind.Wall then
			continue
		end
		local stats = ArmyService.getStats(unit.kind)
		if not stats then
			continue
		end
		unit.attackTimer -= dt

		local tower = unit.kind == Kind.Tower
		local cx, cz = ArmyService.getCenter(owner)

		-- Leash (mobile units only).
		if not tower then
			local lx, lz = unit.x - cx, unit.z - cz
			local fromCenter2 = lx * lx + lz * lz
			if fromCenter2 > LEASH2 then
				unit.returning = true
			elseif unit.returning and fromCenter2 < RETURN2 then
				unit.returning = false
			end
			if unit.returning then
				clearTarget(unit)
				continue
			end
		end

		local follow = owner.command == "follow"
		local searchX, searchZ, searchRadius
		if tower then
			searchX, searchZ, searchRadius = unit.x, unit.z, stats.Range
		elseif follow then
			searchX, searchZ, searchRadius = unit.x, unit.z, math.max(ARMY.AggroRadius, stats.Range)
		else
			searchX, searchZ, searchRadius = cx, cz, math.max(ARMY.GuardRadius, stats.Range)
		end

		-- Validate the current target.
		local tx, tz, extra = targetPosition(unit)
		if unit.hasTarget then
			if not tx then
				clearTarget(unit)
			else
				local gx, gz = (tx :: number) - searchX, (tz :: number) - searchZ
				local keep = searchRadius + 4
				if (tower or not follow) and gx * gx + gz * gz > keep * keep then
					clearTarget(unit) -- wandered off the guarded spot / out of tower range
					tx = nil
				end
			end
		end

		-- Look for a new target (staggered across ticks to spread the cost).
		if not unit.hasTarget and (unit.id + tick) % ARMY.RetargetTicks == 0 then
			acquire(unit, owner, searchX, searchZ, searchRadius)
			tx, tz, extra = targetPosition(unit)
		end

		if not unit.hasTarget or not tx then
			unit.inRange = false
			unit.chargeUntil = 0
			continue
		end

		unit.tx, unit.tz = tx :: number, tz
		local dx, dz = (tx :: number) - unit.x, tz - unit.z
		local range = stats.Range + extra
		unit.inRange = dx * dx + dz * dz <= range * range

		if unit.inRange then
			attack(unit, owner, stats, tx :: number, tz, now)
		elseif stats.Charge then
			unit.chargeUntil = 0 -- target slipped out of range mid-charge
		end
	end
end

function CombatService.start(bumpEvent: RemoteEvent, knockback: RemoteEvent)
	knockbackEvent = knockback
	bumpEvent.OnServerEvent:Connect(onBump)
	Players.PlayerRemoving:Connect(function(player)
		lastBump[player] = nil
		protectedUntil[player] = nil
		playerEffects[player] = nil
	end)
end

return CombatService
