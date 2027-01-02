@tool
extends RefCounted
## Audio bus layout and effects, edited live on the editor's AudioServer and saved to the
## project's bus layout file (as the editor's Audio panel does), undoable.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Props := preload("res://addons/godot_mcp/editor/content/props.gd")

const BUS_PROPS := ["volume_db", "mute", "solo", "bypass_effects", "send", "name"]

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"audio.buses": buses,
		"audio.files_changed": files_changed,
		"audio.bus_add": bus_add,
		"audio.bus_remove": bus_remove,
		"audio.bus_set": bus_set,
		"audio.effect_add": effect_add,
		"audio.effect_remove": effect_remove,
		"audio.effect_set": effect_set,
	}


## Saves the live layout; called from do/undo so both directions reach the file.
func save_layout() -> void:
	ResourceSaver.save(AudioServer.generate_bus_layout(), _layout_path())


## Godot reads the layout only at startup. Without this, the next bus edit would write the old
## buses back over a file the server restored.
func files_changed(p: Dictionary) -> void:
	var path: String = _layout_path()
	if not path in p.paths:
		return
	var layout: AudioBusLayout = AudioBusLayout.new()
	if FileAccess.file_exists(path):
		layout = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as AudioBusLayout
	if layout != null:
		AudioServer.set_bus_layout(layout)


func buses(_p: Dictionary) -> Variant:
	return {"layout": _layout_path(), "buses": range(AudioServer.bus_count).map(_bus)}


func bus_add(p: Dictionary) -> Variant:
	var name: String = str(p.get("name", ""))
	if name.is_empty():
		return ctx.err("Pass the new bus name.")
	if AudioServer.get_bus_index(name) != -1:
		return ctx.err('Bus "%s" already exists.' % name)
	var at: int = int(p.get("index", AudioServer.bus_count))
	if at < 1 or at > AudioServer.bus_count:
		return ctx.err("index must be 1..%d (0 is Master)." % AudioServer.bus_count)
	var send: String = str(p.get("send", "Master"))
	var result: Dictionary = _record(
		"bus %s" % name,
		[
			[AudioServer, "add_bus", [at]],
			[AudioServer, "set_bus_name", [at, name]],
			[AudioServer, "set_bus_send", [at, send]],
		],
		[[AudioServer, "remove_bus", [at]]]
	)
	result["index"] = at
	return result


func bus_remove(p: Dictionary) -> Variant:
	var i: Variant = _index(p)
	if ctx.is_err(i):
		return i
	if i == 0:
		return ctx.err("The Master bus cannot be removed.")
	return _record("remove bus %s" % p.name, [[AudioServer, "remove_bus", [i]]], _rebuild(i, i))


func bus_set(p: Dictionary) -> Variant:
	var i: Variant = _index(p)
	if ctx.is_err(i):
		return i
	var values: Dictionary = p.get("values", {})
	if values.is_empty():
		return ctx.err(
			'Pass values like {"volume_db": -6, "mute": true, "send": "Music", "name": "Voice"}.'
		)
	var calls: Variant = _bus_calls(i, values)
	if ctx.is_err(calls):
		return calls
	return _record("bus %s %s" % [p.name, ", ".join(values.keys())], calls[0], calls[1])


func effect_add(p: Dictionary) -> Variant:
	var i: Variant = _index(p)
	if ctx.is_err(i):
		return i
	var cls: String = str(p.get("type", ""))
	if (
		not ClassDB.class_exists(cls)
		or not ClassDB.is_parent_class(cls, "AudioEffect")
		or not ClassDB.can_instantiate(cls)
	):
		return ctx.err(
			"type must be an AudioEffect class like AudioEffectReverb or AudioEffectCompressor."
		)
	var fx: AudioEffect = ClassDB.instantiate(cls)
	var failed: Variant = Props.assign(ctx, fx, p.get("values", {}), cls)
	if ctx.is_err(failed):
		return failed
	var count: int = AudioServer.get_bus_effect_count(i)
	var at: int = int(p.get("index", count))
	if at < 0 or at > count:
		return ctx.err("index must be 0..%d." % count)
	var result: Dictionary = _record(
		"bus %s add %s" % [p.name, cls],
		[[AudioServer, "add_bus_effect", [i, fx, at]]],
		[[AudioServer, "remove_bus_effect", [i, at]]]
	)
	result["index"] = at
	return result


func effect_remove(p: Dictionary) -> Variant:
	var at: Variant = _effect(p)
	if ctx.is_err(at):
		return at
	var fx: AudioEffect = AudioServer.get_bus_effect(at[0], at[1])
	var undo: Array = [
		[AudioServer, "add_bus_effect", [at[0], fx, at[1]]],
		[
			AudioServer,
			"set_bus_effect_enabled",
			[at[0], at[1], AudioServer.is_bus_effect_enabled(at[0], at[1])],
		],
	]
	return _record(
		"bus %s remove effect %d" % [p.name, at[1]],
		[[AudioServer, "remove_bus_effect", [at[0], at[1]]]],
		undo
	)


## Effect properties; "enabled" switches the effect on the bus.
func effect_set(p: Dictionary) -> Variant:
	var at: Variant = _effect(p)
	if ctx.is_err(at):
		return at
	var fx: AudioEffect = AudioServer.get_bus_effect(at[0], at[1])
	var values: Dictionary = (p.get("values", {}) as Dictionary).duplicate()
	var do_calls: Array = []
	var undo_calls: Array = []
	if values.has("enabled"):
		do_calls.append(
			[AudioServer, "set_bus_effect_enabled", [at[0], at[1], bool(values.enabled)]]
		)
		undo_calls.append(
			[
				AudioServer,
				"set_bus_effect_enabled",
				[at[0], at[1], AudioServer.is_bus_effect_enabled(at[0], at[1])],
			]
		)
		values.erase("enabled")
	if not values.is_empty():
		var steps: Variant = Props.plan(ctx, fx, values, fx.get_class())
		if ctx.is_err(steps):
			return steps
		for s: Array in steps:
			do_calls.append([s[0], "set", [s[1], s[2]]])
			undo_calls.append([s[0], "set", [s[1], s[3]]])
	if do_calls.is_empty():
		return ctx.err('Pass values like {"room_size": 0.8, "enabled": false}.')
	return _record(
		"bus %s effect %d %s" % [p.name, at[1], ", ".join((p.values as Dictionary).keys())],
		do_calls,
		undo_calls
	)


## Godot can store this setting as a uid://, which ResourceSaver does not accept.
func _layout_path() -> String:
	return ctx.normalize_path(
		str(
			ProjectSettings.get_setting(
				"audio/buses/default_bus_layout", "res://default_bus_layout.tres"
			)
		)
	)


func _bus(i: int) -> Dictionary:
	var row: Dictionary = {"name": AudioServer.get_bus_name(i), "volume_db": AudioServer.get_bus_volume_db(i)}
	if i > 0:
		row["send"] = str(AudioServer.get_bus_send(i))
	if AudioServer.is_bus_mute(i):
		row["mute"] = true
	if AudioServer.is_bus_solo(i):
		row["solo"] = true
	if AudioServer.is_bus_bypassing_effects(i):
		row["bypass_effects"] = true
	var effects: Array = []
	for e: int in AudioServer.get_bus_effect_count(i):
		var fx: AudioEffect = AudioServer.get_bus_effect(i, e)
		var item: Dictionary = {"class": fx.get_class()}
		if not AudioServer.is_bus_effect_enabled(i, e):
			item["enabled"] = false
		item.merge(Props.compact(fx, 0))
		effects.append(item)
	if not effects.is_empty():
		row["effects"] = effects
	return row


func _index(p: Dictionary, key: String = "name") -> Variant:
	var name: String = str(p.get(key, ""))
	var i: int = AudioServer.get_bus_index(name)
	if i == -1:
		var names: PackedStringArray = PackedStringArray(
			range(AudioServer.bus_count).map(
				func(b: int) -> String: return AudioServer.get_bus_name(b)
			)
		)
		return ctx.err('No audio bus "%s"; buses: %s.' % [name, ", ".join(names)])
	return i


## One undo action whose do and undo are ordered call lists, followed by saving the layout.
func _record(what: String, do_calls: Array, undo_calls: Array) -> Dictionary:
	var save: Array = [[self, "save_layout", []]]
	var ur: EditorUndoRedoManager = ctx.begin("audio " + what)
	ur.add_do_method(Props.runner(), "run", do_calls + save)
	ur.force_fixed_history()
	ur.add_undo_method(Props.runner(), "run", undo_calls + save)
	ctx.commit(_layout_path(), true, true)
	return {"changed": [what], "saved": [_layout_path()]}


## Calls that recreate bus `i` exactly (settings and effects) at index `at`.
func _rebuild(i: int, at: int) -> Array:
	var calls: Array = [
		[AudioServer, "add_bus", [at]],
		[AudioServer, "set_bus_name", [at, AudioServer.get_bus_name(i)]],
	]
	calls.append([AudioServer, "set_bus_volume_db", [at, AudioServer.get_bus_volume_db(i)]])
	calls.append([AudioServer, "set_bus_mute", [at, AudioServer.is_bus_mute(i)]])
	calls.append([AudioServer, "set_bus_solo", [at, AudioServer.is_bus_solo(i)]])
	calls.append(
		[AudioServer, "set_bus_bypass_effects", [at, AudioServer.is_bus_bypassing_effects(i)]]
	)
	calls.append([AudioServer, "set_bus_send", [at, AudioServer.get_bus_send(i)]])
	for e: int in AudioServer.get_bus_effect_count(i):
		calls.append([AudioServer, "add_bus_effect", [at, AudioServer.get_bus_effect(i, e), e]])
		calls.append(
			[
				AudioServer,
				"set_bus_effect_enabled",
				[at, e, AudioServer.is_bus_effect_enabled(i, e)],
			]
		)
	return calls


## The [do, undo] AudioServer calls that set bus `i` to `values`, or an error.
func _bus_calls(i: int, values: Dictionary) -> Variant:
	var do_calls: Array = []
	var undo_calls: Array = []
	for key: String in values:
		var v: Variant = values[key]
		match str(key):
			"volume_db":
				if not typeof(v) in [TYPE_INT, TYPE_FLOAT]:
					return ctx.err("volume_db must be a number.")
				do_calls.append([AudioServer, "set_bus_volume_db", [i, float(v)]])
				undo_calls.append(
					[AudioServer, "set_bus_volume_db", [i, AudioServer.get_bus_volume_db(i)]]
				)
			"mute", "solo", "bypass_effects":
				var getter: String = {
					"mute": "is_bus_mute",
					"solo": "is_bus_solo",
					"bypass_effects": "is_bus_bypassing_effects",
				}[key]
				do_calls.append([AudioServer, "set_bus_" + str(key), [i, bool(v)]])
				undo_calls.append(
					[AudioServer, "set_bus_" + str(key), [i, AudioServer.call(getter, i)]]
				)
			"send":
				if AudioServer.get_bus_index(str(v)) == -1 or str(v) == AudioServer.get_bus_name(i):
					return ctx.err("send must be the name of another bus.")
				do_calls.append([AudioServer, "set_bus_send", [i, StringName(str(v))]])
				undo_calls.append([AudioServer, "set_bus_send", [i, AudioServer.get_bus_send(i)]])
			"name":
				if AudioServer.get_bus_index(str(v)) != -1:
					return ctx.err('Bus "%s" already exists.' % v)
				do_calls.append([AudioServer, "set_bus_name", [i, str(v)]])
				undo_calls.append([AudioServer, "set_bus_name", [i, AudioServer.get_bus_name(i)]])
			_:
				return ctx.err(
					'Bus property "%s" is unknown; use %s.' % [key, ", ".join(BUS_PROPS)]
				)
	return [do_calls, undo_calls]


func _effect(p: Dictionary) -> Variant:
	var i: Variant = _index(p)
	if ctx.is_err(i):
		return i
	var e: int = int(p.get("index", -1))
	if e < 0 or e >= AudioServer.get_bus_effect_count(i):
		return ctx.err(
			(
				"Bus %s has no effect %d; it has %d (list them with buses)."
				% [p.name, e, AudioServer.get_bus_effect_count(i)]
			)
		)
	return [i, e]
