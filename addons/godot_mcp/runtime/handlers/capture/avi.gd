extends RefCounted


## Minimal RIFF AVI with one MJPG video stream and an idx1 index.
static func encode(frames: Array[PackedByteArray], fps: int, size: Vector2i) -> PackedByteArray:
	var largest: int = 0
	for f: PackedByteArray in frames:
		largest = maxi(largest, f.size())
	var o: PackedByteArray = PackedByteArray()
	_cc(o, "RIFF")
	_u32(o, 0)
	_cc(o, "AVI ")
	var hdrl: int = _list(o, "hdrl")
	_cc(o, "avih")
	_u32(o, 56)
	for v: int in [
		1000000 / fps,
		largest * fps,
		0,
		0x10,
		frames.size(),
		0,
		1,
		largest,
		size.x,
		size.y,
		0,
		0,
		0,
		0,
	]:
		_u32(o, v)
	var strl: int = _list(o, "strl")
	_cc(o, "strh")
	_u32(o, 56)
	_cc(o, "vids")
	_cc(o, "MJPG")
	for v: int in [0, 0, 0, 1, fps, 0, frames.size(), largest, 0xffffffff, 0]:
		_u32(o, v)
	for v: int in [0, 0, size.x, size.y]:
		_u16(o, v)
	_cc(o, "strf")
	_u32(o, 40)
	_u32(o, 40)
	_u32(o, size.x)
	_u32(o, size.y)
	_u16(o, 1)
	_u16(o, 24)
	_cc(o, "MJPG")
	for v: int in [size.x * size.y * 3, 0, 0, 0, 0]:
		_u32(o, v)
	_end(o, strl)
	_end(o, hdrl)
	var movi: int = _list(o, "movi")
	var index: Array = []
	for f: PackedByteArray in frames:
		# idx1 offsets are relative to the "movi" fourcc.
		index.append([o.size() - movi - 4, f.size()])
		_cc(o, "00dc")
		_u32(o, f.size())
		o.append_array(f)
		if f.size() % 2 == 1:
			o.append(0)
	_end(o, movi)
	_cc(o, "idx1")
	_u32(o, index.size() * 16)
	for entry: Array in index:
		_cc(o, "00dc")
		_u32(o, 0x10)
		_u32(o, entry[0])
		_u32(o, entry[1])
	_patch(o, 4, o.size() - 8)
	return o


static func _list(o: PackedByteArray, kind: String) -> int:
	_cc(o, "LIST")
	var at: int = o.size()
	_u32(o, 0)
	_cc(o, kind)
	return at


static func _end(o: PackedByteArray, at: int) -> void:
	_patch(o, at, o.size() - at - 4)


static func _cc(o: PackedByteArray, s: String) -> void:
	o.append_array(s.to_ascii_buffer())


static func _u16(o: PackedByteArray, v: int) -> void:
	o.append(v & 0xff)
	o.append((v >> 8) & 0xff)


static func _u32(o: PackedByteArray, v: int) -> void:
	for shift: int in [0, 8, 16, 24]:
		o.append((v >> shift) & 0xff)


static func _patch(o: PackedByteArray, at: int, v: int) -> void:
	for i: int in 4:
		o[at + i] = (v >> (i * 8)) & 0xff
