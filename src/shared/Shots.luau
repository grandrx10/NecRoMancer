--!strict
-- "Shot" packets: the server tells clients a projectile was fired so they can
-- draw it. Hits are decided on the server; this is visuals only.
--
-- Packet:  u16 count | count x 13-byte records
-- Record:  u16 shooterId | u8 kind | i16 fromX | i16 fromZ | i16 toX | i16 toZ | u16 flight ms

local Shots = {}

Shots.Kind = table.freeze({
	Arrow = 0,
	Fireball = 1,
	Slam = 2, -- a Brute's ground slam (from = to = the brute)
	FlameArrow = 3,
	IceArrow = 4,
	IceBolt = 5, -- ice wizard
	Boulder = 6, -- catapult
})

Shots.HEADER_SIZE = 2
Shots.RECORD_SIZE = 13
Shots.MAX_PER_PACKET = 60

local HEADER = Shots.HEADER_SIZE
local RECORD = Shots.RECORD_SIZE
local SCALE = 32

local function packPos(v: number): number
	return math.clamp(math.round(v * SCALE), -32768, 32767)
end

export type Shot = {
	shooterId: number,
	kind: number,
	fromX: number,
	fromZ: number,
	toX: number,
	toZ: number,
	flight: number, -- seconds
}

function Shots.pack(list: { Shot }, first: number, count: number): buffer
	local b = buffer.create(HEADER + count * RECORD)
	buffer.writeu16(b, 0, count)
	for i = 0, count - 1 do
		local s = list[first + i]
		local o = HEADER + i * RECORD
		buffer.writeu16(b, o, s.shooterId)
		buffer.writeu8(b, o + 2, s.kind)
		buffer.writei16(b, o + 3, packPos(s.fromX))
		buffer.writei16(b, o + 5, packPos(s.fromZ))
		buffer.writei16(b, o + 7, packPos(s.toX))
		buffer.writei16(b, o + 9, packPos(s.toZ))
		buffer.writeu16(b, o + 11, math.clamp(math.round(s.flight * 1000), 0, 65535))
	end
	return b
end

-- Calls fn for each shot in a packet. Ignores malformed packets.
function Shots.unpack(
	b: buffer,
	fn: (shooterId: number, kind: number, fromX: number, fromZ: number, toX: number, toZ: number, flight: number) -> ()
)
	local len = buffer.len(b)
	if len < HEADER then
		return
	end
	local count = buffer.readu16(b, 0)
	if len < HEADER + count * RECORD then
		return
	end
	for i = 0, count - 1 do
		local o = HEADER + i * RECORD
		fn(
			buffer.readu16(b, o),
			buffer.readu8(b, o + 2),
			buffer.readi16(b, o + 3) / SCALE,
			buffer.readi16(b, o + 5) / SCALE,
			buffer.readi16(b, o + 7) / SCALE,
			buffer.readi16(b, o + 9) / SCALE,
			buffer.readu16(b, o + 11) / 1000
		)
	end
end

return Shots
