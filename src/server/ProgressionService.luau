--!strict
-- Spirits, XP, levels, stat points, class points and unlocks per player.
--
-- Each level gives one stat point (+1% to an army stat) and one class point
-- (spent in the unlock tree, Config.SkillTree).
-- Everything resets when the necromancer dies.
--
-- Published as Player attributes for the HUD:
--   Spirits, XP, Level, XPNext, Kills, StatPoints, ClassPoints,
--   Stat_<name> (points spent), Unlocked_<node> (bool)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.Shared.Config)
local Snapshot = require(ReplicatedStorage.Shared.Snapshot)
local Units = require(script.Parent.Units)

local PROG = Config.Progression
local TREE = Config.SkillTree
local Kind = Snapshot.Kind

type PlayerState = {
	spirits: number,
	xp: number, -- toward the next level
	level: number,
	kills: number,
	statPoints: number,
	classPoints: number,
	stats: { [string]: number },
	unlocked: { [string]: boolean },
}

-- XP and spirits for killing each kind, from Config.Units (Spirits only on
-- human NPCs) plus villagers.
local KIND_XP: { [number]: number } = { [Kind.Villager] = PROG.VillagerXp }
local KIND_SPIRITS: { [number]: number } = { [Kind.Villager] = PROG.VillagerSpirits }
for name, kind in Snapshot.KindByName do
	local stats = (Config.Units :: any)[name]
	if stats then
		KIND_XP[kind] = stats.XpValue or 0
		if stats.Spirits then
			KIND_SPIRITS[kind] = stats.Spirits
		end
	end
end

local IS_STAT: { [string]: boolean } = {}
for _, name in PROG.Stats do
	IS_STAT[name] = true
end

local ProgressionService = {}

local states: { [Player]: PlayerState } = {}

local function xpForNext(level: number): number
	return PROG.XpPerLevelFactor * level
end

local function publish(player: Player, s: PlayerState)
	player:SetAttribute("Spirits", s.spirits)
	player:SetAttribute("XP", s.xp)
	player:SetAttribute("Level", s.level)
	player:SetAttribute("XPNext", if s.level >= PROG.LevelCap then 0 else xpForNext(s.level))
	player:SetAttribute("Kills", s.kills)
	player:SetAttribute("StatPoints", s.statPoints)
	player:SetAttribute("ClassPoints", s.classPoints)
	for _, name in PROG.Stats do
		player:SetAttribute("Stat_" .. name, s.stats[name] or 0)
	end
	for _, node in TREE.Order do
		player:SetAttribute("Unlocked_" .. node, s.unlocked[node] == true)
	end
end

local function levelUp(s: PlayerState)
	s.level += 1
	s.statPoints += PROG.StatPointsPerLevel
	s.classPoints += PROG.ClassPointsPerLevel
end

local function addXp(s: PlayerState, amount: number)
	s.xp += amount
	while s.level < PROG.LevelCap and s.xp >= xpForNext(s.level) do
		s.xp -= xpForNext(s.level)
		levelUp(s)
	end
	if s.level >= PROG.LevelCap then
		s.xp = 0
	end
end

local function reset(player: Player)
	local s: PlayerState = {
		spirits = PROG.StartingSpirits + Config.Debug.BonusSpirits,
		xp = 0,
		level = 1,
		kills = 0,
		statPoints = 0,
		classPoints = 0,
		stats = {},
		unlocked = {},
	}
	for _ = 1, Config.Debug.BonusLevels do
		if s.level < PROG.LevelCap then
			levelUp(s)
		end
	end
	states[player] = s
	publish(player, s)
end

-- Queries ---------------------------------------------------------------------

function ProgressionService.getSpirits(player: Player): number
	local s = states[player]
	return if s then s.spirits else 0
end

function ProgressionService.getLevel(player: Player): number
	local s = states[player]
	return if s then s.level else 1
end

function ProgressionService.isUnlocked(player: Player, node: string): boolean
	local s = states[player]
	return s ~= nil and s.unlocked[node] == true
end

-- Army multipliers from this player's stat points.
function ProgressionService.getMods(player: Player): Units.Mods
	local s = states[player]
	local function pts(name: string): number
		return if s then s.stats[name] or 0 else 0
	end
	local per = PROG.StatPercentPerPoint
	return {
		damage = 1 + pts("Damage") * per,
		health = 1 + pts("Health") * per,
		speed = 1 + pts("MoveSpeed") * per,
		regen = 1 + pts("Regeneration") * per,
		attackSpeed = 1 + pts("AttackSpeed") * per,
	}
end

-- Spending ----------------------------------------------------------------------

-- Spends spirits if the player has enough. Returns whether it did.
function ProgressionService.trySpend(player: Player, amount: number): boolean
	local s = states[player]
	if not s or s.spirits < amount then
		return false
	end
	s.spirits -= amount
	publish(player, s)
	return true
end

local function onSpendStat(player: Player, stat: unknown)
	local s = states[player]
	if not s or typeof(stat) ~= "string" or not IS_STAT[stat] or s.statPoints <= 0 then
		return
	end
	s.statPoints -= 1
	s.stats[stat] = (s.stats[stat] or 0) + 1
	publish(player, s)
end

local function onUnlock(player: Player, nodeName: unknown)
	local s = states[player]
	if not s or typeof(nodeName) ~= "string" then
		return
	end
	local node = TREE.Nodes[nodeName]
	if not node or s.unlocked[nodeName] or s.classPoints < node.Cost then
		return
	end
	if node.Requires and not s.unlocked[node.Requires] then
		return
	end
	s.classPoints -= node.Cost
	s.unlocked[nodeName] = true
	publish(player, s)
end

-- Rewards -----------------------------------------------------------------------

function ProgressionService.addSpirits(player: Player, amount: number)
	local s = states[player]
	if s then
		s.spirits += amount
		publish(player, s)
	end
end

function ProgressionService.onUnitKill(killer: Units.Owner, victim: Units.Unit)
	local player = killer.player
	local s = player and states[player]
	if not (player and s) then
		return
	end
	s.kills += 1
	addXp(s, KIND_XP[victim.kind] or 0)
	s.spirits += KIND_SPIRITS[victim.kind] or 0
	publish(player, s)
end

function ProgressionService.onPlayerKill(killer: Units.Owner, victim: Player)
	local player = killer.player
	local s = player and states[player]
	if not (player and s) then
		return
	end
	s.kills += 1
	addXp(s, PROG.PlayerKillBaseXp + PROG.PlayerKillXpPerLevel * ProgressionService.getLevel(victim))
	publish(player, s)
end

-- Setup ---------------------------------------------------------------------------

local deathEvent: RemoteEvent

-- Meta points shown on the death screen (they do nothing until the next version).
local function pointsEarned(s: PlayerState): number
	return s.level * PROG.MetaPointsPerLevel + math.floor(s.kills * PROG.MetaPointsPerKill)
end

local function onPlayerAdded(player: Player)
	reset(player)
	local function onCharacter(character: Model)
		local humanoid = character:WaitForChild("Humanoid", 10) :: Humanoid?
		if humanoid then
			humanoid.Died:Connect(function()
				local s = states[player]
				if s then
					deathEvent:FireClient(player, s.level, s.kills, pointsEarned(s))
				end
				reset(player)
			end)
		end
	end
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
end

function ProgressionService.start(spendStatEvent: RemoteEvent, unlockEvent: RemoteEvent, death: RemoteEvent)
	deathEvent = death
	spendStatEvent.OnServerEvent:Connect(onSpendStat)
	unlockEvent.OnServerEvent:Connect(onUnlock)
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
end

return ProgressionService
