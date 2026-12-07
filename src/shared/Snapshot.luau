--!strict
-- Snapshot packet format, shared by server (pack) and client (unpack).
--
-- Packet:  f64 serverTime | u16 count | count x 9-byte records
-- Record:  u16 id | u8 kind | u8 flags | i16 x | i16 z | u8 hp fraction
-- Flags:   bit 7 friendly, bit 4 burning, bit 3 slowed, bits 0-2 state
-- Positions are stored in 1/32 stud steps, covering +-1024 studs.

local Snapshot = {}

Snapshot.HEADER_SIZE = 10
Snapshot.RECORD_SIZE = 9
Snapshot.POS_SCALE = 32

-- Unit name (as in Config.Units) <-> kind number.
Snapshot.KindByName = table.freeze({
	Villager = 0,
	Zombie = 1,
	Archer = 2,
	Wizard = 3,
	Tower = 4,
	Wall = 5, -- walls are drawn from their server Part, never sent in snapshots
	Sword = 6,
	Brute = 7,
	Soldier = 8, -- human NPC swordsman
	Knight = 9,
	Rider = 10,
	Catapult = 11,
	FlameArcher = 12,
	IceArcher = 13,
	IceWizard = 14,
	HumanKnight = 15,
	HumanRider = 16,
} :: { [string]: number })

Snapshot.Kind = Snapshot.KindByName

-- Kind number -> unit name.
local names: { [number]: string } = {}
for name, kind in Snapshot.KindByName do
	names[kind] = name
end
Snapshot.NameByKind = table.freeze(names)

-- Status bits (Snapshot.write's `status`).
Snapshot.Status = table.freeze({
	Slowed = 1,
	Burning = 2,
})

Snapshot.State = table.freeze({
	Idle = 0,
	Move = 1,
	Attack = 2,
	Charge = 3,
	Rise = 4,
	Dead = 5,
})

local HEADER = Snapshot.HEADER_SIZE
local RECORD = Snapshot.RECORD_SIZE
local SCALE = Snapshot.POS_SCALE

local function packPos(v: number): number
	return math.clamp(math.round(v * SCALE), -32768, 32767)
end

function Snapshot.create(count: number, serverTime: number): buffer
	local b = buffer.create(HEADER + count * RECORD)
	buffer.writef64(b, 0, serverTime)
	buffer.writeu16(b, 8, count)
	return b
end

-- i is 0-based. status: Snapshot.Status bits.
function Snapshot.write(
	b: buffer,
	i: number,
	id: number,
	kind: number,
	friendly: boolean,
	state: number,
	x: number,
	z: number,
	hpFraction: number,
	status: number
)
	local o = HEADER + i * RECORD
	buffer.writeu16(b, o, id)
	buffer.writeu8(b, o + 2, kind)
	buffer.writeu8(b, o + 3, bit32.bor(if friendly then 128 else 0, bit32.lshift(bit32.band(status, 3), 3), bit32.band(state, 7)))
	buffer.writei16(b, o + 4, packPos(x))
	buffer.writei16(b, o + 6, packPos(z))
	buffer.writeu8(b, o + 8, math.clamp(math.round(hpFraction * 255), 0, 255))
end

-- Returns serverTime, count, or nil if the buffer is malformed.
function Snapshot.header(b: buffer): (number?, number)
	local len = buffer.len(b)
	if len < HEADER then
		return nil, 0
	end
	local count = buffer.readu16(b, 8)
	if len < HEADER + count * RECORD then
		return nil, 0
	end
	return buffer.readf64(b, 0), count
end

-- i is 0-based. Returns id, kind, friendly, state, x, z, hpFraction, status.
function Snapshot.read(b: buffer, i: number): (number, number, boolean, number, number, number, number, number)
	local o = HEADER + i * RECORD
	local flags = buffer.readu8(b, o + 3)
	return buffer.readu16(b, o),
		buffer.readu8(b, o + 2),
		bit32.band(flags, 128) ~= 0,
		bit32.band(flags, 7),
		buffer.readi16(b, o + 4) / SCALE,
		buffer.readi16(b, o + 6) / SCALE,
		buffer.readu8(b, o + 8) / 255,
		bit32.band(bit32.rshift(flags, 3), 3)
end

return Snapshot
