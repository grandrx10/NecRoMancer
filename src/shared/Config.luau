--!strict
-- Every tuning number in the game lives here. Game logic reads from this
-- module and never hard-codes a value.

local Config = {}

-- Necromancer -----------------------------------------------------------

Config.Player = {
	MaxHealth = 50,
	RegenPerSecond = 0.5, -- Roblox's default Health script: 1% of MaxHealth per second
	WalkSpeed = 16,
	-- The bump attack hits one target at a time (the nearest), then waits
	-- BumpCooldown before it can hit again, like any other unit's attack.
	BumpDamage = 3,
	BumpCooldown = 1,
	BumpUnitRadius = 2.5, -- client: touching a unit within this horizontal distance
	BumpPlayerRadius = 4, -- client: touching another necromancer within this distance
	BumpMaxDistance = 7, -- studs; server rejects bumps farther than this (allows for lag)
	SpawnProtection = 3, -- seconds, ends early on attack
	RespawnTime = 5, -- seconds on the death screen
	SpawnMinDistance = 150, -- respawn at least this far from other necromancers when possible
}

-- Army ------------------------------------------------------------------

Config.Army = {
	MaxUnits = 50,
	MoveSpeed = 16 * 1.2, -- 1.2x a necromancer's walk speed (times each unit's SpeedMult)
	SlowFactor = 0.5, -- speed multiplier while slowed by ice
	AggroRadius = 12, -- attack hostiles this close
	LeashRadius = 30, -- stop chasing and return past this distance from the necromancer
	GuardRadius = 12, -- attack radius around a commanded guard spot
	ReturnRadius = 15, -- a leashed unit resumes fighting once back within this distance
	RetargetTicks = 3, -- idle units look for a target every this many ticks (staggered)
	PlayerHitRadius = 1, -- added to a unit's range when its target is a necromancer
	MaxCommandDistance = 250, -- guard / cursor points are clamped to this far from the necromancer
	HoldThreshold = 0.2, -- seconds of holding left click before the army follows the cursor
	CursorSendRate = 10, -- cursor updates per second while holding
	SummonRiseTime = 0.5,
	DeathTime = 0.3, -- dead units stay in snapshots this long so clients can show them falling

	-- Loose follow blob: golden-angle spiral of slots around the necromancer.
	BlobInnerRadius = 3,
	BlobSpacing = 1.4, -- ~2.5 studs between neighbouring slots
	ArriveRadius = 0.5, -- close enough to a slot to stop
	SeparationRadius = 2, -- units closer than this push apart
	SeparationStrength = 4,

	-- Units regenerate RegenAmount HP every RegenInterval seconds. Each
	-- Regeneration point shortens the interval by StatPercentPerPoint.
	RegenInterval = 10,
	RegenAmount = 1,
}

-- SpeedMult scales Config.Army.MoveSpeed (1 = 1.2x a necromancer).
-- Burn: Damage is dealt over BurnTime seconds instead of at once.
-- Slow / SlowTime: hostiles hit move at Config.Army.SlowFactor speed.
-- Charge: stands still for AttackInterval, then fires (wizards).
-- Human NPC units (Soldier, HumanKnight, HumanRider) give Spirits to their killer.
Config.Units = {
	Zombie = {
		Cost = 1,
		Health = 5,
		Damage = 2,
		AttackInterval = 1,
		Range = 3,
		XpValue = 1,
	},
	Sword = {
		Cost = 2,
		Health = 6,
		Damage = 3,
		AttackInterval = 1,
		Range = 3,
		XpValue = 2,
	},
	Knight = {
		Cost = 5,
		Health = 12,
		Damage = 4,
		AttackInterval = 1,
		Range = 3,
		XpValue = 5,
	},
	-- A knight zombie on a zombie horse: 20% faster.
	Rider = {
		Cost = 7,
		Health = 12,
		Damage = 4,
		AttackInterval = 1,
		Range = 3.2,
		SpeedMult = 1.2,
		XpValue = 6,
	},
	-- A big zombie: every 2 s it slams, hitting every hostile around it and
	-- knocking them back.
	Brute = {
		Cost = 3,
		Health = 12,
		Damage = 4,
		AttackInterval = 2,
		Range = 3.5,
		SplashRadius = 4.5,
		Knockback = 6, -- studs units are pushed; necromancers get an equivalent shove
		SpeedMult = 0.95,
		XpValue = 4,
	},
	Archer = {
		Cost = 2,
		Health = 4,
		Damage = 2,
		AttackInterval = 1,
		Range = 25,
		ProjectileSpeed = 60,
		SpeedMult = 0.95,
		XpValue = 2,
	},
	FlameArcher = {
		Cost = 4,
		Health = 4,
		Damage = 5, -- burned over BurnTime
		BurnTime = 3,
		AttackInterval = 1,
		Range = 25,
		ProjectileSpeed = 60,
		SpeedMult = 0.95,
		XpValue = 3,
	},
	IceArcher = {
		Cost = 4,
		Health = 4,
		Damage = 2,
		Slow = true,
		SlowTime = 2,
		AttackInterval = 1,
		Range = 25,
		ProjectileSpeed = 60,
		SpeedMult = 0.95,
		XpValue = 3,
	},
	-- A catapult with a zombie working it. Lobs boulders that splash.
	Catapult = {
		Cost = 15,
		Health = 10,
		Damage = 5,
		AttackInterval = 2,
		Range = 50, -- double an archer's
		SplashRadius = 5,
		ProjectileSpeed = 35,
		SpeedMult = 0.95,
		XpValue = 8,
	},
	Wizard = {
		Cost = 4,
		Health = 4,
		Damage = 3,
		AttackInterval = 2, -- charge time; stands still while charging
		Charge = true,
		Range = 30,
		SplashRadius = 6,
		ProjectileSpeed = 40,
		SpeedMult = 0.95,
		XpValue = 3,
	},
	IceWizard = {
		Cost = 7,
		Health = 4,
		Damage = 3,
		AttackInterval = 2,
		Charge = true,
		Range = 30,
		SplashRadius = 6,
		Slow = true,
		SlowTime = 2,
		ProjectileSpeed = 40,
		SpeedMult = 0.95,
		XpValue = 4,
	},
	-- Placed at the cursor. Never moves; shoots like an archer.
	Tower = {
		Cost = 8,
		Health = 50,
		Damage = 2,
		AttackInterval = 1,
		Range = 25,
		ProjectileSpeed = 60,
		XpValue = 5,
		Radius = 1.5, -- half the pillar width; blocks movement this close
	},
	-- A straight wall between two points (snaps to your towers). Never fights.
	-- Blocks zombies and necromancers of every side.
	Wall = {
		Cost = 5,
		Health = 50,
		XpValue = 3,
		MaxLength = 32,
		MinLength = 4,
		Thickness = 1.5,
		Height = 7,
		TowerSnapRadius = 4, -- wall ends this close to one of your towers snap onto it
	},

	-- Human NPCs ------------------------------------------------------------
	-- Swordsmen: Sword Zombie stats on an armoured human.
	Soldier = {
		Cost = 0,
		Health = 6,
		Damage = 3,
		AttackInterval = 1,
		Range = 3,
		XpValue = 3,
		Spirits = 2, -- spirits for the killer
	},
	HumanKnight = {
		Cost = 0,
		Health = 12,
		Damage = 4,
		AttackInterval = 1,
		Range = 3,
		XpValue = 6,
		Spirits = 5,
	},
	HumanRider = {
		Cost = 0,
		Health = 12,
		Damage = 4,
		AttackInterval = 1,
		Range = 3.2,
		SpeedMult = 1.2,
		XpValue = 7,
		Spirits = 7,
	},
}

Config.Projectiles = {
	HitRadius = 2, -- a shot hits if its target is this close to where it lands
	-- Shooters aim where a moving target will be when the shot lands. 1 = perfect
	-- lead, 0 = aim at where it is now.
	LeadFactor = 1,
	ArcHeight = 3, -- visual arc of arrows (fireballs arc twice as high)
}

-- Placement (Tower and Wall) ---------------------------------------------

Config.Placement = {
	MaxDistance = 60, -- placement points must be this close to the necromancer
}

-- Unlock tree -------------------------------------------------------------
-- Each level gives one class point to spend here. `Requires` names the node
-- that must be unlocked first. Each node unlocks the unit of the same name.

Config.SkillTree = {
	Order = {
		"Sword",
		"Brute",
		"Knight",
		"Rider",
		"Archer",
		"FlameArcher",
		"IceArcher",
		"Catapult",
		"Wizard",
		"IceWizard",
		"Tower",
		"Wall",
	},
	Nodes = {
		Sword = { Cost = 1, Requires = nil :: string? },
		Brute = { Cost = 1, Requires = "Sword" :: string? },
		Knight = { Cost = 1, Requires = "Sword" :: string? },
		Rider = { Cost = 1, Requires = "Knight" :: string? },
		Archer = { Cost = 1, Requires = nil :: string? },
		FlameArcher = { Cost = 1, Requires = "Archer" :: string? },
		IceArcher = { Cost = 1, Requires = "Archer" :: string? },
		Catapult = { Cost = 1, Requires = "Archer" :: string? },
		Wizard = { Cost = 1, Requires = nil :: string? },
		IceWizard = { Cost = 1, Requires = "Wizard" :: string? },
		Tower = { Cost = 1, Requires = nil :: string? },
		Wall = { Cost = 1, Requires = "Tower" :: string? },
	},
}

-- Everything you can summon. `Unlock` is the tree node required (nil =
-- always available). `Placed` units are put down at the cursor. The summon
-- bar only shows unlocked units, in the order they were unlocked; hotkeys
-- 1-9 and 0 follow the bar.
Config.Summons = {
	Zombie = { Title = "Zombie", Unlock = nil :: string?, Placed = false },
	Sword = { Title = "Sword Zombie", Unlock = "Sword" :: string?, Placed = false },
	Brute = { Title = "Brute Zombie", Unlock = "Brute" :: string?, Placed = false },
	Knight = { Title = "Knight Zombie", Unlock = "Knight" :: string?, Placed = false },
	Rider = { Title = "Horse Rider Zombie", Unlock = "Rider" :: string?, Placed = false },
	Archer = { Title = "Archer Zombie", Unlock = "Archer" :: string?, Placed = false },
	FlameArcher = { Title = "Flame Archer Zombie", Unlock = "FlameArcher" :: string?, Placed = false },
	IceArcher = { Title = "Ice Archer Zombie", Unlock = "IceArcher" :: string?, Placed = false },
	Catapult = { Title = "Catapult Zombie", Unlock = "Catapult" :: string?, Placed = false },
	Wizard = { Title = "Wizard Zombie", Unlock = "Wizard" :: string?, Placed = false },
	IceWizard = { Title = "Ice Wizard Zombie", Unlock = "IceWizard" :: string?, Placed = false },
	Tower = { Title = "Tower Zombie", Unlock = "Tower" :: string?, Placed = true },
	Wall = { Title = "Wall Zombie", Unlock = "Wall" :: string?, Placed = true },
}

-- Progression -----------------------------------------------------------

Config.Progression = {
	StartingSpirits = 5,
	LevelCap = 30,
	XpPerLevelFactor = 5, -- XP for next level = factor * current level
	StatPointsPerLevel = 1,
	ClassPointsPerLevel = 1,
	Stats = { "Damage", "Health", "MoveSpeed", "Regeneration", "AttackSpeed" },
	StatPercentPerPoint = 0.01,
	VillagerXp = 2,
	VillagerSpirits = 1,
	PlayerKillBaseXp = 10,
	PlayerKillXpPerLevel = 2,
	MetaPointsPerLevel = 1, -- death screen points (no effect until the next version)
	MetaPointsPerKill = 0.2,
}

-- World -----------------------------------------------------------------

Config.World = {
	CellSize = 8,
	GridSize = 192, -- cells per side; 192 * 8 = 1536 studs
	MaxPlayers = 12,

	MountainRanges = { 3, 5 },
	RiverCount = { 2, 3 },
	RiverWidthCells = 3,
	BridgesPerRiver = { 1, 2 },
	BridgeMinSpacing = 300,
	VillageCount = { 11, 15 },
	VillageMinSpacing = 170,
	-- Cities: big towns players capture (see Config.Cities). The first city
	-- placed gets the first tier in CityTierPlan, and so on.
	CityCount = { 4, 6 },
	CityTierPlan = { 3, 2, 2, 1, 1, 1 },
	CityMinSpacing = 380,
	HousesPerVillage = { 5, 10 },
}

Config.Villagers = {
	Health = 5,
	WalkSpeed = 4,
	FleeSpeed = 10,
	FleeTime = 3,
	IdleTime = { 2, 6 },
	-- Villages spawn people in batches.
	VillageSpawnInterval = 20,
	VillageBatchSize = { 3, 5 },
	VillageMaxAlive = 8,
	WildSpawnInterval = 3,
	WildMinPlayerDistance = 60,
	MapCap = 160,
	WanderRadius = 20, -- how far from home a villager strolls
	VillageRadius = 30, -- village villagers spawn and stroll within this of the plaza
	WildSpawnAttempts = 10,
}

-- Roaming soldier groups: spawn out of every player's view, wander, and
-- chase and attack necromancers (and their armies) they spot.
Config.Soldiers = {
	MaxGroups = 9,
	GroupSize = { 4, 16 },
	SpawnInterval = 12, -- seconds between new groups (while under MaxGroups)
	SpawnMinPlayerDistance = 230, -- beyond snapshot range, so nobody sees them appear
	RoamSpeed = 8,
	ChaseSpeed = 14,
	DetectRadius = 55, -- start chasing a necromancer this close
	GiveUpRadius = 90, -- stop chasing past this distance
}

-- Soldier camps: tents with a garrison. They pop up out of every player's
-- view; when their soldiers are wiped out the camp burns down, and a new
-- one appears somewhere else later.
Config.Camps = {
	MaxCamps = 4,
	SpawnInterval = 40, -- seconds between new camps (while under MaxCamps)
	GarrisonSize = { 8, 14 },
	GuardRadius = 60, -- defenders chase necromancers this far from camp
	BurnTime = 5, -- seconds the camp burns before it is gone
}

-- Villages sometimes send out a batch of swordsmen who guard the village.
Config.VillageGuards = {
	Interval = 25, -- seconds between tries
	Chance = 0.5, -- chance a try spawns a batch at a random unguarded village
	Size = { 3, 6 },
	GuardRadius = 45,
	MaxGroups = 8,
}

-- Cities: clear out every villager and soldier to take one. You then own it
-- for OwnTime seconds, earning the tier's IncomeSpirits every IncomeInterval.
-- Another necromancer standing in it without you for CaptureTime takes it
-- from you. When OwnTime runs out its people return and it is lost.
--
-- Tiers: 1 open town; 2 a few walls and knights; 3 walled all round (1-3
-- gates) with a big army. City walls block necromancers and units alike.
Config.Cities = {
	OwnTime = 300,
	IncomeInterval = 3,
	CaptureTime = 3,
	WallHeight = 9,
	Tiers = {
		{
			RadiusCells = 9, -- 72 studs
			Villagers = 12,
			Garrison = { Soldier = { 16, 22 } },
			IncomeSpirits = 1,
			Walls = "none",
		},
		{
			RadiusCells = 11,
			Villagers = 14,
			Garrison = { Soldier = { 16, 20 }, HumanKnight = { 6, 9 } },
			IncomeSpirits = 2,
			Walls = "corners", -- an L of wall at each corner, wide gaps between
		},
		{
			RadiusCells = 13,
			Villagers = 16,
			Garrison = { Soldier = { 20, 24 }, HumanKnight = { 10, 13 }, HumanRider = { 5, 8 } },
			IncomeSpirits = 3,
			Walls = "ring", -- a full ring with Gates gates
			Gates = { 1, 3 },
		},
	} :: { { RadiusCells: number, Villagers: number, Garrison: { [string]: { number } }, IncomeSpirits: number, Walls: string, Gates: { number }? } },
}

-- Simulation & networking -------------------------------------------------

Config.Sim = {
	TickRate = 10, -- server unit updates per second
	SpatialBucketSize = 16,
	SnapshotRadius = 200,
	FarRadius = 100, -- units beyond this are sent every other tick (5 Hz)
	PacketMaxUnits = 95, -- keeps each UnreliableRemoteEvent payload under ~900 bytes
	RenderDelay = 0.1, -- clients draw 100 ms behind the server
	MaxExtrapolate = 0.15, -- seconds a client may guess ahead of the newest sample
	StaleTime = 0.4, -- client drops a unit not seen for this long
}

-- Testing -----------------------------------------------------------------

Config.Debug = {
	GiveTestArmy = false, -- real players spawn with a free full army
	BonusSpirits = 0, -- extra spirits on spawn, for testing summoning
	BonusLevels = 0, -- start this many levels up (gives class and stat points), for testing
	FakePlayers = 3, -- data-only enemy necromancers with armies (12 for the performance test)
	FakeArmySize = 12, -- units per fake necromancer (50 for the performance test)
	Seed = nil :: number?, -- set a number to get the same map every run
	TestUnitsPerPlayer = 50,
	FakeWanderRadius = 350, -- fake necromancers wander within this distance of the origin
	SimulateFakeSnapshots = true, -- build (but don't send) snapshots for fake players, for honest server cost
	ShowStats = true, -- on-screen performance overlay
}

-- Camera ----------------------------------------------------------------

Config.Camera = {
	Pitch = 60, -- degrees down from flat
	DefaultDistance = 100,
	MinDistance = 70,
	MaxDistance = 140,
	ZoomStep = 10,
	FollowSharpness = 12, -- higher = snappier follow
	ZoomSharpness = 10,
}

-- Rigid walk --------------------------------------------------------------

Config.Walk = {
	ArmSwing = math.rad(45), -- peak swing at full walk speed
	LegSwing = math.rad(45),
	NeckSway = math.rad(4),
	StepsPerStud = 0.55, -- radians of swing phase per stud travelled
	BlendSharpness = 12, -- how fast swing eases in and out
}

return Config
