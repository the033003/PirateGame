@tool
extends RefCounted
## Conversion and insertion of Animation track keys.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

var ctx: McpContext


func key_value(anim: Animation, i: int, k: int) -> Variant:
	match anim.track_get_type(i):
		Animation.TYPE_METHOD:
			return {
				"method": str(anim.method_track_get_name(i, k)),
				"args": ctx.out(anim.method_track_get_params(i, k)),
			}
		Animation.TYPE_BEZIER:
			return {
				"value": anim.bezier_track_get_key_value(i, k),
				"in": ctx.out(anim.bezier_track_get_key_in_handle(i, k)),
				"out": ctx.out(anim.bezier_track_get_key_out_handle(i, k)),
			}
		Animation.TYPE_AUDIO:
			return {
				"stream": ctx.out(anim.audio_track_get_key_stream(i, k)),
				"start": anim.audio_track_get_key_start_offset(i, k),
				"end": anim.audio_track_get_key_end_offset(i, k),
			}
		Animation.TYPE_ANIMATION:
			return str(anim.animation_track_get_key_animation(i, k))
	return ctx.out(anim.track_get_key_value(i, k))


func insert(anim: Animation, i: int, time: float, value: Variant, transition: float) -> int:
	match anim.track_get_type(i):
		Animation.TYPE_BEZIER:
			return anim.bezier_track_insert_key(i, time, value[0], value[1], value[2])
		Animation.TYPE_AUDIO:
			return anim.audio_track_insert_key(i, time, value[0], value[1], value[2])
		Animation.TYPE_ANIMATION:
			return anim.animation_track_insert_key(i, time, value)
	return anim.track_insert_key(i, time, value, transition)


## Key value in the form _insert takes.
func raw_key(anim: Animation, i: int, k: int) -> Variant:
	match anim.track_get_type(i):
		Animation.TYPE_BEZIER:
			return [
				anim.bezier_track_get_key_value(i, k),
				anim.bezier_track_get_key_in_handle(i, k),
				anim.bezier_track_get_key_out_handle(i, k),
			]
		Animation.TYPE_AUDIO:
			return [
				anim.audio_track_get_key_stream(i, k),
				anim.audio_track_get_key_start_offset(i, k),
				anim.audio_track_get_key_end_offset(i, k),
			]
		Animation.TYPE_ANIMATION:
			return anim.animation_track_get_key_animation(i, k)
	return anim.track_get_key_value(i, k)


## Parses a key value for the track's type. Returns {"value": v} or an error.
func parse_key(t: Dictionary, i: int, raw: Variant) -> Variant:
	var anim: Animation = t.anim
	match anim.track_get_type(i):
		Animation.TYPE_METHOD:
			return _parse_method_key(raw)
		Animation.TYPE_BEZIER:
			return _parse_bezier_key(raw)
		Animation.TYPE_AUDIO:
			return _parse_audio_key(raw)
		Animation.TYPE_ANIMATION:
			return {"value": StringName(str(raw))}
	return _parse_plain_key(t, i, raw)


func _parse_method_key(raw: Variant) -> Variant:
	if typeof(raw) != TYPE_DICTIONARY or not raw.has("method"):
		return ctx.err('A method key value is {"method": "name", "args": [...]}.')
	var args: Dictionary = ctx.parse(raw.get("args", []))
	if ctx.is_err(args):
		return args
	return {"value": {"method": StringName(str(raw.method)), "args": args.value}}


func _parse_bezier_key(raw: Variant) -> Variant:
	var spec: Dictionary = raw if typeof(raw) == TYPE_DICTIONARY else {"value": raw}
	var handles: Array = []
	for h: String in ["in", "out"]:
		var parsed: Dictionary = ctx.parse(
			spec.get(h, "Vector2(%s, 0)" % ("-0.25" if h == "in" else "0.25")), TYPE_VECTOR2
		)
		if ctx.is_err(parsed):
			return parsed
		handles.append(parsed.value)
	return {"value": [float(spec.get("value", 0.0)), handles[0], handles[1]]}


func _parse_audio_key(raw: Variant) -> Variant:
	var spec: Dictionary = raw if typeof(raw) == TYPE_DICTIONARY else {"stream": raw}
	var stream: Dictionary = ctx.parse(spec.get("stream", ""), TYPE_OBJECT)
	if ctx.is_err(stream):
		return stream
	if not stream.value is AudioStream:
		return ctx.err('An audio key needs stream: preload("res://….wav") of an AudioStream.')
	return {"value": [stream.value, float(spec.get("start", 0.0)), float(spec.get("end", 0.0))]}


## Keys that are one value: transform and blend shape tracks, and value tracks.
func _parse_plain_key(t: Dictionary, i: int, raw: Variant) -> Variant:
	var anim: Animation = t.anim
	match anim.track_get_type(i):
		Animation.TYPE_POSITION_3D, Animation.TYPE_SCALE_3D:
			return ctx.parse(raw, TYPE_VECTOR3)
		Animation.TYPE_ROTATION_3D:
			return ctx.parse(raw, TYPE_QUATERNION)
		Animation.TYPE_BLEND_SHAPE:
			return ctx.parse(raw, TYPE_FLOAT)
	# Value track: use the animated property's current type.
	var player: AnimationPlayer = t.player
	var base: Node = player.get_node_or_null(player.root_node)
	var path: NodePath = anim.track_get_path(i)
	var n: Node = (
		base.get_node_or_null(NodePath(str(path).get_slice(":", 0))) if base != null else null
	)
	var prop: String = str(path.get_concatenated_subnames())
	if n != null and not prop.is_empty():
		var current: Variant = n.get_indexed(NodePath(prop))
		if not prop.contains(":"):
			return ctx.parse_for(n, prop, raw)
		return ctx.parse(raw, typeof(current))
	return ctx.parse(raw)
