@tool
extends RefCounted
## AnimationPlayer content: list, read, create/remove animations, tracks and keys of every type,
## retime/scale, copy between players, seek and capture. Every edit is one undo step.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const McpAnimationCapture := preload("res://addons/godot_mcp/editor/content/animation_capture.gd")
const McpAnimationKeys := preload("res://addons/godot_mcp/editor/content/animation_keys.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")

const TRACK_TYPES := [
	"value",
	"position_3d",
	"rotation_3d",
	"scale_3d",
	"blend_shape",
	"method",
	"bezier",
	"audio",
	"animation",
]
const INTERP := ["nearest", "linear", "cubic", "linear_angle", "cubic_angle"]
const UPDATE := ["continuous", "discrete", "capture"]
const LOOP := ["none", "linear", "pingpong"]

var ctx: McpContext
var _key_codec: McpAnimationKeys = McpAnimationKeys.new()


## "lib/name" as [library, animation]; the default library is "".
static func _split(full: String) -> Array:
	return [full.get_slice("/", 0), full.get_slice("/", 1)] if full.contains("/") else ["", full]


## The player's library `lib_name`, or a new one to add with _add.
static func _library(player: AnimationPlayer, lib_name: String) -> AnimationLibrary:
	if player.has_animation_library(lib_name):
		return player.get_animation_library(lib_name)
	return AnimationLibrary.new()


func setup() -> void:
	_key_codec.ctx = ctx


func methods() -> Dictionary:
	return {
		"animation.list": list,
		"animation.read": read,
		"animation.create": create,
		"animation.add_library": add_library,
		"animation.remove": remove,
		"animation.set": set_props,
		"animation.add_track": add_track,
		"animation.remove_track": remove_track,
		"animation.set_track": set_track,
		"animation.insert_key": insert_key,
		"animation.remove_key": remove_key,
		"animation.set_key": set_key,
		"animation.shift": shift,
		"animation.scale": scale,
		"animation.copy": copy,
		"animation.seek": seek,
	}


func list(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var out: Array = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_front()
		stack.append_array(n.get_children())
		if not n is AnimationPlayer:
			continue
		var player: AnimationPlayer = n
		var anims: Array = []
		for name: String in player.get_animation_list():
			var a: Animation = player.get_animation(name)
			anims.append(
				{
					"name": str(name),
					"length": snappedf(a.length, 0.0001),
					"loop": LOOP[a.loop_mode],
					"tracks": a.get_track_count(),
				}
			)
		var libs: Array = []
		for lib: StringName in player.get_animation_library_list():
			var res: AnimationLibrary = player.get_animation_library(lib)
			libs.append(
				(
					str(lib)
					if res.resource_path.is_empty() or res.resource_path.contains("::")
					else "%s=%s" % [lib, res.resource_path]
				)
			)
		out.append({"node": ctx.rel(root, player), "libraries": libs, "animations": anims})
	return out


func read(p: Dictionary) -> Variant:
	var t: Variant = _resolve(p)
	if ctx.is_err(t):
		return t
	var anim: Animation = t.anim
	var out: Dictionary = {
		"length": snappedf(anim.length, 0.0001),
		"loop": LOOP[anim.loop_mode],
		"step": snappedf(anim.step, 0.0001),
	}
	if p.has("track"):
		var i: int = int(p.track)
		if i < 0 or i >= anim.get_track_count():
			return ctx.err(
				(
					"Track %d does not exist; %s has %d tracks."
					% [i, p.animation, anim.get_track_count()]
				)
			)
		out.track = i
		out.merge(_track(anim, i))
		return out
	var tracks: Array = []
	for i: int in anim.get_track_count():
		tracks.append(_track(anim, i))
	out.tracks = tracks
	return out


func create(p: Dictionary) -> Variant:
	var player: Variant = _player(p)
	if ctx.is_err(player):
		return player
	var full: String = str(p.get("animation", ""))
	var names: Array = _split(full)
	if names[1].is_empty() and player.has_animation_library(names[0]):
		return ctx.err('Library "%s" already exists on %s.' % [names[0], p.node])
	var lib: AnimationLibrary = _library(player, names[0])
	if lib.has_animation(names[1]):
		return ctx.err('Animation "%s" already exists; edit it or pick another name.' % full)
	var anim: Animation = Animation.new()
	var e: Variant = _apply_props(anim, p)
	if ctx.is_err(e):
		return e
	var ur: EditorUndoRedoManager = ctx.begin("create animation %s" % full, player)
	_add(ur, player, lib, names, anim if not names[1].is_empty() else null)
	ctx.commit(ctx.file_of(lib))
	return {"created": full}


## Adds the AnimationLibrary file `path` to the player. The scene stores a reference to it.
func add_library(p: Dictionary) -> Variant:
	var player: Variant = _player(p)
	if ctx.is_err(player):
		return player
	var name: String = str(p.get("name", ""))
	var path: String = ctx.normalize_path(str(p.get("path", "")))
	for bad: String in ["/", ":", ",", "["]:
		if name.contains(bad):
			return ctx.err('A library name cannot contain "%s"; pick another name.' % bad)
	if player.has_animation_library(name):
		return ctx.err('Library "%s" already exists on %s; pick another name.' % [name, p.node])
	if not ResourceLoader.exists(path):
		return ctx.err("%s does not exist." % path)
	var loaded: Resource = load(path)
	if loaded == null:
		return ctx.err("%s does not load; check it with godot_validate resources." % path)
	if not loaded is AnimationLibrary:
		return ctx.err("%s is a %s, not an AnimationLibrary." % [path, loaded.get_class()])
	var lib: AnimationLibrary = loaded
	# Godot takes the same library only once per player.
	for other: StringName in player.get_animation_library_list():
		if player.get_animation_library(other) == lib:
			return ctx.err('%s is already on %s as "%s".' % [path, p.node, other])
	var ur: EditorUndoRedoManager = ctx.begin("add library %s" % name, player)
	_add(ur, player, lib, [name], null)
	ctx.commit()
	return {"added": name, "animations": lib.get_animation_list().size()}


func remove(p: Dictionary) -> Variant:
	var t: Variant = _resolve(p)
	if ctx.is_err(t):
		return t
	var ur: EditorUndoRedoManager = ctx.begin("remove animation %s" % p.animation, t.player)
	ur.add_do_method(t.lib, "remove_animation", t.name)
	ur.add_undo_method(t.lib, "add_animation", t.name, t.anim)
	ur.add_undo_reference(t.anim)
	ctx.commit(ctx.file_of(t.lib))
	return {"removed": p.animation}


func set_props(p: Dictionary) -> Variant:
	return _edit(
		p,
		"set %s" % p.get("animation", ""),
		func(anim: Animation) -> Variant: return _apply_props(anim, p)
	)


func add_track(p: Dictionary) -> Variant:
	var type: int = Common.enum_value(TRACK_TYPES, p.get("type", "value"))
	if type < 0:
		return ctx.err("type must be one of %s." % ", ".join(TRACK_TYPES))
	var target: String = str(p.get("target", ""))
	if target.is_empty():
		return ctx.err(
			(
				'Pass target: the track path, like "Body:position" (node path relative to the'
				+ " player's root, then :property)."
			)
		)
	var index: Array = [-1]
	var result: Variant = _edit(
		p,
		"add %s track %s" % [TRACK_TYPES[type], target],
		func(anim: Animation) -> Variant:
			if anim.find_track(NodePath(target), type) != -1:
				return ctx.err(
					"%s already has a %s track for %s." % [p.animation, TRACK_TYPES[type], target]
				)
			var i: int = anim.add_track(type, int(p.get("index", -1)))
			anim.track_set_path(i, NodePath(target))
			index[0] = i
			return _apply_track(anim, i, p)
	)
	if ctx.is_err(result):
		return result
	result.track = index[0]
	return result


func remove_track(p: Dictionary) -> Variant:
	return _edit(
		p,
		"remove track",
		func(anim: Animation) -> Variant:
			var e: Variant = _check_track(anim, p)
			if ctx.is_err(e):
				return e
			anim.remove_track(int(p.track))
			return null
	)


func set_track(p: Dictionary) -> Variant:
	return _edit(
		p,
		"set track",
		func(anim: Animation) -> Variant:
			var e: Variant = _check_track(anim, p)
			if ctx.is_err(e):
				return e
			if p.has("target"):
				anim.track_set_path(int(p.track), NodePath(str(p.target)))
			return _apply_track(anim, int(p.track), p)
	)


func insert_key(p: Dictionary) -> Variant:
	var t: Variant = _resolve(p)
	if ctx.is_err(t):
		return t
	var e: Variant = _check_track(t.anim, p)
	if ctx.is_err(e):
		return e
	var i: int = int(p.track)
	var time: float = float(p.get("time", 0.0))
	if time < 0.0:
		return ctx.err("time must be 0 or more.")
	var value: Variant = _key_codec.parse_key(t, i, p.get("value"))
	if ctx.is_err(value):
		return value
	var key: Array = [-1]
	var result: Variant = _edit(
		p,
		"insert key",
		func(anim: Animation) -> Variant:
			key[0] = _key_codec.insert(anim, i, time, value.value, float(p.get("transition", 1.0)))
			return null
	)
	if ctx.is_err(result):
		return result
	result.key = key[0]
	return result


func remove_key(p: Dictionary) -> Variant:
	return _edit(
		p,
		"remove key",
		func(anim: Animation) -> Variant:
			var k: Variant = _key_index(anim, p)
			if ctx.is_err(k):
				return k
			anim.track_remove_key(int(p.track), k)
			return null
	)


func set_key(p: Dictionary) -> Variant:
	var t: Variant = _resolve(p)
	if ctx.is_err(t):
		return t
	var e: Variant = _check_track(t.anim, p)
	if ctx.is_err(e):
		return e
	var i: int = int(p.track)
	var value: Variant = null
	if p.has("value"):
		value = _key_codec.parse_key(t, i, p.value)
		if ctx.is_err(value):
			return value
	return _edit(
		p,
		"set key",
		func(anim: Animation) -> Variant:
			var k: Variant = _key_index(anim, p)
			if ctx.is_err(k):
				return k
			var time: float = anim.track_get_key_time(i, k)
			var val: Variant = value.value if value != null else null
			if val == null:
				val = _key_codec.raw_key(anim, i, k)
			var tr: float = float(p.get("transition", anim.track_get_key_transition(i, k)))
			anim.track_remove_key(i, k)
			_key_codec.insert(anim, i, float(p.get("time", time)), val, tr)
			return null
	)


## Moves keys at or after `time` (default 0) by `offset` seconds; grows the length to fit.
func shift(p: Dictionary) -> Variant:
	var offset: float = float(p.get("offset", 0.0))
	var from: float = float(p.get("time", 0.0))
	return _edit(
		p,
		"shift keys",
		func(anim: Animation) -> Variant:
			var end: float = anim.length
			for i: int in anim.get_track_count():
				if p.has("track") and int(p.track) != i:
					continue
				var keys: Array = []
				for k: int in range(anim.track_get_key_count(i) - 1, -1, -1):
					var t: float = anim.track_get_key_time(i, k)
					if t >= from - 0.00001:
						keys.append(
							[t, _key_codec.raw_key(anim, i, k), anim.track_get_key_transition(i, k)]
						)
						anim.track_remove_key(i, k)
				for key: Array in keys:
					var t: float = maxf(0.0, float(key[0]) + offset)
					end = maxf(end, t)
					_key_codec.insert(anim, i, t, key[1], key[2])
			anim.length = end
			return null
	)


## Multiplies every key time and the length by `factor`.
func scale(p: Dictionary) -> Variant:
	var factor: float = float(p.get("factor", 1.0))
	if factor <= 0.0:
		return ctx.err("factor must be greater than 0.")
	return _edit(
		p,
		"scale time",
		func(anim: Animation) -> Variant:
			for i: int in anim.get_track_count():
				var keys: Array = []
				for k: int in range(anim.track_get_key_count(i) - 1, -1, -1):
					keys.append(
						[
							anim.track_get_key_time(i, k),
							_key_codec.raw_key(anim, i, k),
							anim.track_get_key_transition(i, k),
						]
					)
					anim.track_remove_key(i, k)
				for key: Array in keys:
					_key_codec.insert(anim, i, float(key[0]) * factor, key[1], key[2])
			anim.length *= factor
			return null
	)


func copy(p: Dictionary) -> Variant:
	var t: Variant = _resolve(p)
	if ctx.is_err(t):
		return t
	var to: Variant = _player({"scene": p.get("scene", ""), "node": p.get("to", p.node)})
	if ctx.is_err(to):
		return to
	var full: String = str(p.get("name", t.name))
	var names: Array = _split(full)
	var lib: AnimationLibrary = _library(to, names[0])
	if lib.has_animation(names[1]):
		return ctx.err(
			'%s already has animation "%s"; pass name: for the copy.' % [p.get("to", p.node), full]
		)
	var ur: EditorUndoRedoManager = ctx.begin("copy animation %s" % p.animation, to)
	_add(ur, to, lib, names, t.anim.duplicate(true))
	ctx.commit(ctx.file_of(lib))
	return {"created": "%s:%s" % [p.get("to", p.node), full]}


## Poses the scene at `time` and returns a PNG of it; the pose is reverted afterwards.
func seek(p: Dictionary) -> Variant:
	if DisplayServer.get_name() == "headless":
		var message: String = (
			'Seek screenshots need a visible editor; start it with godot_editor {action: "start"}'
			+ " without headless."
		)
		return ctx.err(message)
	var t: Variant = _resolve(p)
	if ctx.is_err(t):
		return t
	return await McpAnimationCapture.seek(ctx, p, t)


func _track(anim: Animation, i: int) -> Dictionary:
	var type: Animation.TrackType = anim.track_get_type(i)
	var out: Dictionary = {"type": TRACK_TYPES[type], "target": str(anim.track_get_path(i))}
	if (
		type
		in [
			Animation.TYPE_VALUE,
			Animation.TYPE_POSITION_3D,
			Animation.TYPE_ROTATION_3D,
			Animation.TYPE_SCALE_3D,
			Animation.TYPE_BLEND_SHAPE,
		]
	):
		out.interp = INTERP[anim.track_get_interpolation_type(i)]
	if type == Animation.TYPE_VALUE:
		out.update = UPDATE[anim.value_track_get_update_mode(i)]
	if not anim.track_is_enabled(i):
		out.enabled = false
	if not anim.track_get_interpolation_loop_wrap(i):
		out.loop_wrap = false
	var keys: Array = []
	for k: int in anim.track_get_key_count(i):
		var key: Array = [
			snappedf(anim.track_get_key_time(i, k), 0.0001), _key_codec.key_value(anim, i, k),
		]
		var tr: float = anim.track_get_key_transition(i, k)
		if not is_equal_approx(tr, 1.0):
			key.append(tr)
		keys.append(key)
	out.keys = keys
	return out


## Adds to the undo action: `lib` to `player` unless it has it, then `anim` (if any) to `lib`.
func _add(
	ur: EditorUndoRedoManager,
	player: AnimationPlayer,
	lib: AnimationLibrary,
	names: Array,
	anim: Animation
) -> void:
	if not player.has_animation_library(names[0]):
		ur.add_do_method(player, "add_animation_library", names[0], lib)
		ur.add_undo_method(player, "remove_animation_library", names[0])
		ur.add_do_reference(lib)
	if anim != null:
		ur.add_do_method(lib, "add_animation", names[1], anim)
		ur.add_undo_method(lib, "remove_animation", names[1])
		ur.add_do_reference(anim)


func _apply_props(anim: Animation, p: Dictionary) -> Variant:
	if p.has("length"):
		if float(p.length) <= 0.0:
			return ctx.err("length must be greater than 0.")
		anim.length = float(p.length)
	if p.has("loop"):
		var loop: int = Common.enum_value(LOOP, p.loop)
		if loop < 0:
			return ctx.err("loop must be one of %s." % ", ".join(LOOP))
		anim.loop_mode = loop
	if p.has("step"):
		anim.step = float(p.step)
	return null


func _apply_track(anim: Animation, i: int, p: Dictionary) -> Variant:
	if p.has("interp"):
		var v: int = Common.enum_value(INTERP, p.interp)
		if v < 0:
			return ctx.err("interp must be one of %s." % ", ".join(INTERP))
		anim.track_set_interpolation_type(i, v)
	if p.has("update"):
		var v: int = Common.enum_value(UPDATE, p.update)
		if v < 0:
			return ctx.err("update must be one of %s." % ", ".join(UPDATE))
		if anim.track_get_type(i) != Animation.TYPE_VALUE:
			return ctx.err("update applies only to value tracks.")
		anim.value_track_set_update_mode(i, v)
	if p.has("loop_wrap"):
		anim.track_set_interpolation_loop_wrap(i, bool(p.loop_wrap))
	if p.has("enabled"):
		anim.track_set_enabled(i, bool(p.enabled))
	return null


## Applies `change` to the animation as one undo step (snapshot before/after).
func _edit(p: Dictionary, what: String, change: Callable) -> Variant:
	var t: Variant = _resolve(p)
	if ctx.is_err(t):
		return t
	var anim: Animation = t.anim
	var before: Dictionary = _snapshot(anim)
	var result: Variant = change.call(anim)
	if ctx.is_err(result):
		_restore(anim, before)
		return result
	var after: Dictionary = _snapshot(anim)
	var ur: EditorUndoRedoManager = ctx.begin("%s (%s)" % [what, p.animation], t.player)
	ur.add_do_method(self, "_restore", anim, after)
	ur.add_undo_method(self, "_restore", anim, before)
	ctx.commit(ctx.file_of(anim))
	return {"changed": ["%s:%s" % [p.node, p.animation]], "saved": false}


func _snapshot(anim: Animation) -> Dictionary:
	var out: Dictionary = {}
	for info: Dictionary in anim.get_property_list():
		var name: String = str(info.name)
		if (
			int(info.usage) & PROPERTY_USAGE_STORAGE
			and name != "resource_path"
			and name != "script"
		):
			out[name] = anim.get(name)
	return out


func _restore(anim: Animation, snap: Dictionary) -> void:
	anim.clear()
	for name: String in snap:
		anim.set(name, snap[name])
	anim.emit_changed()


func _player(p: Dictionary) -> Variant:
	var n: Variant = ctx.target_node(p)
	if ctx.is_err(n):
		return n
	if not n is AnimationPlayer:
		return ctx.err(
			(
				'%s is a %s, not an AnimationPlayer; list players with action "list".'
				% [p.get("node", ""), n.get_class()]
			)
		)
	return n


func _resolve(p: Dictionary) -> Variant:
	var player: Variant = _player(p)
	if ctx.is_err(player):
		return player
	var full: String = str(p.get("animation", ""))
	if not player.has_animation(full):
		var names: PackedStringArray = player.get_animation_list()
		return ctx.err(
			(
				'Animation "%s" not found on %s; it has: %s.'
				% [full, p.node, ", ".join(names) if not names.is_empty() else "none"]
			)
		)
	var names: Array = _split(full)
	return {
		"player": player,
		"anim": player.get_animation(full),
		"lib": player.get_animation_library(names[0]),
		"name": names[1],
	}


func _check_track(anim: Animation, p: Dictionary) -> Variant:
	if not p.has("track"):
		return ctx.err('Pass track: the track index (see action "read").')
	var i: int = int(p.track)
	if i < 0 or i >= anim.get_track_count():
		return ctx.err(
			"Track %d does not exist; the animation has %d tracks." % [i, anim.get_track_count()]
		)
	return null


func _key_index(anim: Animation, p: Dictionary) -> Variant:
	var e: Variant = _check_track(anim, p)
	if ctx.is_err(e):
		return e
	var i: int = int(p.track)
	if p.has("key"):
		var k: int = int(p.key)
		if k < 0 or k >= anim.track_get_key_count(i):
			return ctx.err(
				"Key %d does not exist; track %d has %d keys." % [k, i, anim.track_get_key_count(i)]
			)
		return k
	if p.has("time"):
		var k: int = anim.track_find_key(i, float(p.time), Animation.FIND_MODE_APPROX)
		if k < 0:
			return ctx.err("No key at time %s on track %d." % [p.time, i])
		return k
	return ctx.err("Pass key: the key index, or time: the key time.")
