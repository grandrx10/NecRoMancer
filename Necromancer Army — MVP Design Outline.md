# Necromancer Army — MVP Design Outline

Dec 6, 2026 · @Richard

## Overview

The MVP is a top-down, blocky, endless-server PvP game: walk around as a necromancer, kill villagers for spirits, spend spirits on an army of up to 50 undead, and wipe other players' armies. Death resets you to level 1.

**Core loop**

1. Bump villagers to kill them and earn spirits and XP.
2. Spend spirits to summon zombies.
3. Use the army to kill more villagers, enemy armies and enemy players.
4. Level up: put a stat point into the army, and at level 5 pick the Magic or Fighter branch.
5. Die, lose everything, respawn at level 1 and try again.

**In the MVP**

- Procedurally generated map: forests, rivers, mountains, villages
- One necromancer class with three units: Zombie, plus Wizard (Magic) or Archer (Fighter)
- Level-up stat points, the level 5 branch choice, the death screen
- Fixed overhead camera, full map screen, keyboard and mouse

**Deferred to the next version**

- Meta points and permanent upgrades (the death screen already shows points earned)
- More necromancer classes, Brute Zombies, monetization, mobile controls
- Saving data between sessions

## Player (Necromancer)

The necromancer has 50 HP, regenerates 0.5 HP per second, moves with WASD only, and attacks by bumping into things. Starts each life with 5 spirits.

| Stat | Value |
| --- | --- |
| Max HP | 50 |
| Regeneration | 0.5 HP/s (1% of max per second) |
| Walk speed | 16 studs/s (Roblox default) |
| Bump damage | 3 |
| Bump cooldown | 1 s (one target per hit) |
| Size | Full-size R15 (NPCs and units are half size) |

**Bump attack.** Touching a villager, an enemy unit or an enemy player deals 3 damage to the nearest one touched, then the attack is on a 1 s cooldown like any other unit's: pushing into a crowd hits one target, not all of them. The server checks the distance and the cooldown before applying damage, so a client cannot fake hits from far away.

**Death and respawn.**

- The whole army collapses: every unit dies.
- Spirits, XP, level, stat points and branch choice all reset.
- The death screen shows level reached, kills, and points earned (points do nothing until the next version).
- Respawn as a level 1 necromancer on open land away from other players, with 3 s of spawn protection that ends early if you attack.

**Rig and animation.** The character uses the R15 rig. A custom procedural walk swings only the shoulders, hips and neck. Elbows, knees, wrists, ankles and the waist stay locked straight, so it moves exactly like classic R6. Block-style body parts and classic colours finish the look.

## Army

Each player can have up to 50 units, summoned with spirits. Units follow the necromancer and fight on their own unless given a command.

| Unit | Unlock | Cost (spirits) | HP | Attack | Range | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Zombie | Start | 1 | 5 | 2 damage, every 1 s | Melee (3 studs) | Green blocky body |
| Sword Zombie | Unlock tree | 2 | 6 | 3 damage, every 1 s | Melee (3 studs) | Zombie with a sword |
| Knight Zombie | Unlock tree (after Sword) | 5 | 12 | 4 damage, every 1 s | Melee (3 studs) | Helm, sword and shield |
| Horse Rider Zombie | Unlock tree (after Knight) | 7 | 12 | 4 damage, every 1 s | Melee | A knight on a zombie horse, 20% faster |
| Brute Zombie | Unlock tree (after Sword) | 3 | 12 | 4 damage to everyone within 4.5 studs, every 2 s, with knockback | Melee (3.5 studs) | Bigger zombie, ground slam, 5% slower |
| Archer Zombie | Unlock tree | 2 | 4 | 2 damage, every 1 s | 25 studs | Arrows aim ahead of a moving target, 5% slower |
| Flame Archer Zombie | Unlock tree (after Archer) | 4 | 4 | Sets the target burning: 5 damage over 3 s (no instant damage) | 25 studs | 5% slower |
| Ice Archer Zombie | Unlock tree (after Archer) | 4 | 4 | 2 damage, and the target moves at half speed for 2 s | 25 studs | 5% slower |
| Catapult Zombie | Unlock tree (after Archer) | 15 | 10 | 5 damage to everyone in a 5-stud radius, every 2 s | 50 studs | A catapult with a zombie beside it, 5% slower |
| Wizard Zombie | Unlock tree | 4 | 4 | 3 damage to everyone in a 6-stud radius | 30 studs | 2 s charge, stands still while charging, 5% slower |
| Ice Wizard Zombie | Unlock tree (after Wizard) | 7 | 4 | As the Wizard, and everything hit moves at half speed for 2 s | 30 studs | 5% slower |

All units are half the necromancer's size and move at 1.2x the necromancer's walk speed (19.2 studs/s), times their own speed modifier above. Slows and burns also affect enemy necromancers. Burning units glow orange and slowed ones icy blue. The cap counts units, not spirits: 50 Zombies or 50 Wizards both fill it.

**Summoning.** Press 1–9 and 0, or click the unit buttons on the HUD. The bar shows Zombie, then each unit in the order you unlocked it, with a 3D portrait of each. The unit rises from the ground beside the necromancer over 0.5 s. A summon with too few spirits or a full army does nothing and the button flashes red.

**Behaviour with no command.** Units follow the necromancer in a loose blob. Any unit with a hostile within 12 studs attacks the nearest one. A unit more than 30 studs from the necromancer stops chasing and returns.

**Commands.**

- **Left click:** the army moves to the clicked spot and guards it, attacking hostiles within 12 studs of that spot.
- **Hold left click:** the army follows the cursor continuously.
- **Space, R or the Recall button:** recall. The army returns to the necromancer and goes back to following.

**Hostiles** are villagers, roaming soldiers, other players' units and other players. Units never damage their own side. A kill made by a unit counts as the owner's kill for spirits and XP.

## Progression

Kills earn XP. Each level gives one stat point worth +1% to the army, and level 5 unlocks the branch choice.

**XP and spirits per kill**

| Kill | XP | Spirits |
| --- | --- | --- |
| Villager | 2 | 1 |
| Enemy Zombie | 1 | 0 |
| Enemy Archer Zombie | 2 | 0 |
| Enemy Wizard Zombie | 3 | 0 |
| Enemy Sword / Brute Zombie | 2 / 4 | 0 |
| Roaming soldier | 3 | 2 |
| Enemy player | 10 + 2 × their level | 0 |

**Level curve.** XP needed for the next level = 5 × current level. Level 5 takes 50 XP in total, about 25 villagers. The level cap is 30 for the MVP.

**Stat points.** Every level-up gives 1 point to spend in the stats panel. Each point adds 1% to the whole army, including units already alive.

| Stat | Effect per point |
| --- | --- |
| Damage | +1% unit damage |
| Health | +1% unit max HP |
| Movement Speed | +1% unit move speed |
| Regeneration | Units regenerate 1 HP every 10 s at base; each point makes that 1% faster |
| Attack Speed | +1% unit attack rate (shorter cooldown and Wizard charge) |

The stats panel shows the number of points spent in each stat.

**Class points and the unlock tree** *(replaces the level 5 branch choice)*. Every level-up also gives 1 class point, spent in the unlock tree (T). Unlocks last until death.

| Node | Requires | Cost (class points) | Unlocks |
| --- | --- | --- | --- |
| Sword Zombie | — | 1 | Sword Zombie |
| Brute Zombie | Sword Zombie | 1 | Brute Zombie |
| Knight Zombie | Sword Zombie | 1 | Knight Zombie |
| Horse Rider Zombie | Knight Zombie | 1 | Horse Rider Zombie |
| Archer Zombie | — | 1 | Archer Zombie |
| Flame Archer Zombie | Archer Zombie | 1 | Flame Archer Zombie |
| Ice Archer Zombie | Archer Zombie | 1 | Ice Archer Zombie |
| Catapult Zombie | Archer Zombie | 1 | Catapult Zombie |
| Wizard Zombie | — | 1 | Wizard Zombie |
| Ice Wizard Zombie | Wizard Zombie | 1 | Ice Wizard Zombie |
| Tower Zombie | — | 1 | Tower Zombie |
| Wall Zombie | Tower Zombie | 1 | Wall Zombie |

The tree is a large, centred, draggable window with a turning 3D portrait of each unit. Costs are 1 point each for now.

**Tower Zombie.** 8 spirits, 50 HP. Placed at the cursor with a preview (click, or drag from the button and release). Never moves; shoots like an Archer (2 damage every 1 s, 25 studs).

**Wall Zombie.** 5 spirits, 50 HP. A straight wall placed by click-and-drag or click-then-click; ends near your own towers snap onto them, and the length is capped (32 studs). Never fights. Blocks zombies and necromancers of every side, friendly or enemy.

Towers and walls count toward the 50-unit army cap and collapse with the rest of the army on death.

**Human units.** Swordsmen (Sword Zombie stats; 2 spirits each when killed), Knights (Knight Zombie stats; 5 spirits) and Horse Riders (Horse Rider Zombie stats; 7 spirits).

**Village guards.** Every 25 s there is a 50% chance a random village without guards sends out a batch of 3–6 swordsmen, who guard it (chasing necromancers within 45 studs). Up to 8 batches at a time.

**Roaming soldiers.** Up to 9 groups of 4–16 armoured human swordsmen spawn out of every player's view, wander the map, and chase and attack any necromancer and army they spot within 55 studs. They leave villagers alone. Each one killed gives 2 spirits.

**Soldier camps.** Up to 4 camps of tents with a campfire and banner rise out of the ground out of every player's view, each guarded by 8–14 soldiers who chase necromancers within 60 studs of camp. When the garrison is wiped out the camp burns down; new ones appear elsewhere later.

**Cities.** Each city starts held by villagers and a garrison, by tier:

| Tier | Size | Walls | Villagers | Garrison | Income |
| --- | --- | --- | --- | --- | --- |
| 1 | 72-stud radius, round | None | 12 | 16–22 swordsmen | +1 spirit / 3 s |
| 2 | 184-stud square | An L of wall at each corner, wide gaps between | 14 | 16–20 swordsmen, 6–9 knights | +2 spirits / 3 s |
| 3 | 216-stud square | A full ring with 1–3 gates | 16 | 20–24 swordsmen, 10–13 knights, 5–8 riders | +3 spirits / 3 s |

City walls block necromancers and units of every side; armies and garrisons path around them to the gates. Kill every villager and defender and the city is clear: stand in it for 3 s to own it. You earn the tier's income while you own it, and nothing spawns there. Another necromancer standing in it for 3 s while you're away takes it from you. 5 minutes after it was cleared, its people and garrison return and it is lost. A banner shows the city's status while you're in it, and the map screen shows every city coloured by who holds it.

## World

Each server generates a new 1536 × 1536-stud map from a random seed when it starts. It holds up to 12 players and runs endlessly, like diep.io.

**Grid.** The map is a 192 × 192 grid of 8-stud cells. Each cell is one type: Grass, Forest, Water, Mountain, Village, Bridge or City Wall. The server keeps this grid, so terrain checks, spawning, forest hiding and the map screen all read the same data.

**Generation order**

1. **Mountains:** Perlin noise above a threshold makes 3–5 ranges. They are drawn as stepped stacks of grey and white blocks. Impassable.
1b. **Border:** a ragged band of mountains, 1–7 cells thick, rings the whole map.
2. **Rivers:** 2–3 rivers wander from one map edge to another, 3 cells (24 studs) wide, as flat blue blocks with invisible walls. Impassable except at bridges.
3. **Bridges:** 1–2 wooden block bridges per river, at least 300 studs apart.
4. **Cities and villages:** 4–6 cities (one tier 3, two tier 2, the rest tier 1; houses, a keep and a flag, walls by tier) at least 380 studs apart, then 11–15 villages on open grass, at least 170 studs apart. Houses have no collision and fade out when you walk near them. Each has 5–10 block houses around a plaza.
5. **Forests:** clumps made with a second noise layer, kept off rivers, mountains and villages. Trees are a brown trunk with green cube leaves, all with no collision. The trees of the forest you are standing in turn see-through for you.
6. **Check:** flood-fill all walkable cells. If any area is sealed off, add a bridge or reroll the seed.

**Block look.** Every part is a block in SmoothPlastic, using classic Roblox colours with slight random shade changes so large areas don't look flat. Neighbouring blocks of the same type are merged into bigger parts to keep the part count low.

**Forest hiding.** Connected forest cells form one forest, and each has an ID. A player and their units inside a forest are hidden from everyone outside it. Anyone in the same forest can see them. Units stop being sent to hidden-from clients, so hiding works even against exploiters. Hiding player characters is done on the client for the MVP, so an exploiter could still see a hidden player; this is noted as a known gap.

**Villagers.** Each has 5 HP. They walk slowly (4 studs/s) to random nearby points or stand still for 2–6 s. When hit, a villager flees at 10 studs/s for 3 s. Villagers never fight back.

**Villager spawning.**

- Each village sends out a batch of 3–5 villagers every 20 s, up to 8 of its own alive at once.
- The wild spawner places 1 villager every 3 s on a random grass or forest cell at least 60 studs from any player.
- The whole map is capped at 160 villagers.

## Camera, controls and UI

The camera sits high above the player at a fixed angle, and everything is controlled with keyboard and mouse.

**Camera.** It is tilted 60° down from flat and always faces north, with no rotation. The default distance is 100 studs. The scroll wheel zooms between 70 and 140 studs, which shows enough of the map to see an army fight. The camera follows the player smoothly.

**Controls**

| Input | Action |
| --- | --- |
| W A S D | Move the necromancer (W = north) |
| Left click | Send the army to that spot |
| Hold left click | Army follows the cursor |
| Space / R | Recall the army |
| 1 – 9 | Summon the unit in that summon-bar slot (Tower and Wall are placed at the cursor) |
| Right click / Esc | Cancel Tower or Wall placement |
| T | Open or close the unlock tree |
| M | Open or close the map |
| Scroll | Zoom |

**HUD**

- HP bar, plus level and XP bar (bottom left)
- Spirit count and army count, e.g. 23 / 50 (top)
- Unit buttons showing cost and hotkey, greyed out when you can't afford them (bottom centre)
- Stats panel with the 5 stats and a + button each, which pulses while unspent points remain (right)
- Branch choice panel at level 5, and the death screen

**Map screen.** M opens a full-screen top-down map drawn from the server's grid. It shows grass, forests, water, mountains, bridges and villages, and your own position as an arrow. Other players are not shown. The map is generated once, when you join.

## Technical architecture

The server simulates every unit and villager as plain data, not as Humanoid models. Each client only draws what it receives and sends commands. That is how 12 players × 50 units plus 120 villagers stays playable.

&#91;embedded content: server and client split · 6 server services, 3 client modules\]

Game state only changes on the server. Clients receive filtered snapshots and send commands back.

**Units as data.** Each unit or villager is a row in a server table: id, owner, type, position, HP, target, state. The server updates them 10 times a second. A spatial hash in 16-stud buckets finds the nearest hostile, and separation steering keeps blobs from stacking.

**Snapshots.** Every tick, the server picks for each player the units within about 200 studs that are not hidden in a forest. It packs each one into about 9 bytes (id, type, state and burn/slow flags, x, z, HP) in a `buffer` and sends it over an `UnreliableRemoteEvent`. 300 visible units comes to about 24 KB/s per player. If that is too much, distant units drop to 5 Hz.

**Client rendering.** Clients keep a pool of half-size block models, place them with `workspace:BulkMoveTo`, and draw them 100 ms behind the server so movement looks smooth. The units' rigid walk is procedural. Arrows and fireballs are hit-checked on the server, and clients only draw the visuals from a "shot" event. Necromancer characters use normal Roblox character replication.

**Rojo layout**

```text
default.project.json
src/
  shared/   -> ReplicatedStorage.Shared
    Config.luau          all tuning numbers
    Grid.luau            cell types, world <-> cell helpers
    Snapshot.luau        buffer pack / unpack
    Types.luau
  server/   -> ServerScriptService.Server
    init.server.luau
    MapGen.luau
    NpcService.luau
    ArmyService.luau
    CombatService.luau
    ProgressionService.luau
    VisibilityService.luau
  client/   -> StarterPlayer.StarterPlayerScripts.Client
    init.client.luau
    UnitRenderer.luau
    InputController.luau
    CameraController.luau
    RigidWalk.luau
    UI/
```

## Open questions and build order

All numbers in this outline live in one `Config` module, so tuning them never requires touching game logic.

**Open questions**

- At 1% per point, a level 30 player who spreads points evenly gets about +6% per stat. Is that too small to feel? 2–3% per point would make level-ups noticeable.
- Should stat points also improve the necromancer, or only the army?
- Should units heal at all with no Regeneration points, for example slowly while out of combat?
- Should there be a way to see players hidden in forests, such as a reveal when they attack?

**Build order** (each step can be played and tested before the next)

- [x] Rojo project, `Config` module, and fixed-camera WASD movement on a flat baseplate
- [ ] Rigid R6-style walk on the R15 rig *(units walk; player walk still being debugged)*
- [x] Unit simulation and snapshot networking with 50 test zombies per player and 12 fake players. **Performance gate: the server stays at 60 Hz and clients run smoothly.**
- [x] Villagers, bump attack, spirits, summoning, army cap
- [ ] Unit combat: Zombie melee, follow, click and hold commands, recall *(built, awaiting playtest)*
- [ ] XP, levels, stat points, class points and unlock tree, Archer, Wizard, Tower and Wall *(built, awaiting playtest)*
- [ ] Map generation: grid, mountains, rivers, bridges, villages, forests, connectivity check *(built, awaiting playtest)*
- [ ] Forest hiding and the map screen *(built, awaiting playtest)*
- [ ] Death, respawn and the death screen *(built, awaiting playtest)*
- [ ] HUD polish, then a 12-player test session *(HUD built; 12-player session not run)*
