extends RefCounted
## Synthetic input for the running game through Input.parse_input_event, so InputMap actions,
## Input.is_action_pressed() and GUI controls all see it like real input. Positions are viewport
## coordinates (the game's design resolution); events are sent in window pixels.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const Controls := preload("res://addons/godot_mcp/runtime/handlers/input/controls.gd")
const McpInputHolds := preload("res://addons/godot_mcp/runtime/handlers/input/holds.gd")
const Game := preload("res://addons/godot_mcp/runtime/handlers/game.gd")
const MAX_TEXT := 4096
const BUTTONS := {
	"left": MOUSE_BUTTON_LEFT, "right": MOUSE_BUTTON_RIGHT, "middle": MOUSE_BUTTON_MIDDLE,
}
const SPECIAL_CHARS := {"\n": KEY_ENTER, "\t": KEY_TAB, "\b": KEY_BACKSPACE}

var rt: McpRuntimeCore
## The Control that the last point of _point was taken from, else null.
var _target: Control = null
var _holds: McpInputHolds = McpInputHolds.new()


func setup() -> void:
	_holds.rt = rt


func methods() -> Dictionary:
	return {
		"input.action": action,
		"input.key": key,
		"input.hold": hold_input,
		"input.cancel_hold": cancel_hold,
		"input.mouse": mouse,
		"input.drag": drag,
		"input.touch": touch,
		"input.wheel": wheel,
		"input.text": text,
		"input.release": release_all,
		"input.settle": settle,
		"input.locate": locate,
		"input.find": find,
		"input.block": block,
	}


func action(p: Dictionary) -> Variant:
	var name: String = str(p.get("name", ""))
	if not InputMap.has_action(name):
		var known: Array = InputMap.get_actions().filter(
			func(a: StringName) -> bool: return not str(a).begins_with("ui_")
		)
		return rt.err(
			'Input action "%s" does not exist; project actions: %s.' % [name, ", ".join(known)]
		)
	var state: String = str(p.get("state", "tap"))
	var hold: float = float(p.get("seconds", 0.0))
	if hold > 0.0:
		state = "press"
	var strength: float = clampf(float(p.get("strength", 1.0)), 0.0, 1.0)
	var ev: InputEventAction = InputEventAction.new()
	ev.action = name
	ev.strength = strength
	var id: String = "action:" + name
	if state != "release":
		ev.pressed = true
		_holds.send(ev, id)
	if state == "tap":
		await _frames(2)
	var up: InputEventAction = InputEventAction.new()
	up.action = name
	up.pressed = false
	if state != "press":
		_holds.send(up, id)
	await _frames(1)
	if hold > 0.0:
		var releases: Dictionary[String, InputEvent] = {id: up}
		_holds.schedule(releases, hold, str(p.get("token", "")))
		return {"action": name, "held": true, "release_in": hold}
	return {"action": name, "state": state, "pressed": Input.is_action_pressed(name)}


func key(p: Dictionary) -> Variant:
	var combo: String = str(p.get("key", ""))
	var parsed: Variant = _parse_combo(combo)
	if typeof(parsed) == TYPE_DICTIONARY and parsed.has("_error"):
		return parsed
	var keys: Array = parsed
	var state: String = str(p.get("state", "tap"))
	var hold: float = float(p.get("seconds", 0.0))
	if hold > 0.0:
		state = "press"
	var main: int = keys[-1]
	var mods: Array = keys.slice(0, keys.size() - 1)
	if state != "release":
		for i: int in mods.size():
			_holds.send(_key_event(mods[i], true, mods.slice(0, i + 1)), "key:%d" % mods[i])
		_holds.send(_key_event(main, true, mods), "key:%d" % main)
	if state == "tap":
		await _frames(2)
	if state != "press":
		_holds.send(_key_event(main, false, mods), "key:%d" % main)
		for i: int in range(mods.size() - 1, -1, -1):
			_holds.send(_key_event(mods[i], false, mods.slice(0, i)), "key:%d" % mods[i])
	await _frames(1)
	if hold > 0.0:
		var releases: Dictionary[String, InputEvent] = {"key:%d" % main: _key_event(main, false, mods)}
		for i: int in range(mods.size() - 1, -1, -1):
			releases["key:%d" % mods[i]] = _key_event(mods[i], false, mods.slice(0, i))
		_holds.schedule(releases, hold, str(p.get("token", "")))
		return {"key": combo, "held": true, "release_in": hold}
	return {"key": combo, "state": state}


## A distinct wire method lets older addons refuse the wait before pressing anything.
func hold_input(p: Dictionary) -> Variant:
	if p.has("name"):
		return await action(p)
	return await key(p)


func cancel_hold(p: Dictionary) -> Variant:
	_holds.cancel(str(p.get("token", "")))
	return {}


## Keeps the developer's real mouse and keyboard out of the game (on), so only agent input reaches
## its nodes, or lets it in again.
func block(p: Dictionary) -> Variant:
	var on: bool = bool(p.get("on", true))
	rt.block_real_input = on
	return {"blocked": on}


func mouse(p: Dictionary) -> Variant:
	var at: Variant = _point(p, "pos")
	if typeof(at) == TYPE_DICTIONARY:
		return at
	var target: Control = _target
	var target_name: String = Game.label(rt.get_tree(), target) if target != null else ""
	var state: String = str(p.get("state", "tap"))
	var button: int = int(BUTTONS.get(str(p.get("button", "left")), 0))
	if button == 0:
		return rt.err('Unknown mouse button "%s"; use left, right or middle.' % p.get("button"))
	_motion(at, Vector2.ZERO, 0)
	if state == "move":
		await _frames(1)
		return {"moved": _vec_text(at)}
	await _frames(1)
	var cover: String = _cover(target) if is_instance_valid(target) else ""
	var clicks: int = 2 if state == "double" else 1
	if state == "double":
		state = "tap"
	for i: int in clicks:
		if state != "release":
			_holds.send(_button_event(button, true, at, i == 1), "button:%d" % button)
		if state == "tap":
			await _frames(1)
		if state != "press":
			_holds.send(_button_event(button, false, at, false), "button:%d" % button)
		await _frames(1)
	var out: Dictionary = {
		"clicked" if state == "tap" else state: _vec_text(at), "button": p.get("button", "left"),
	}
	if p.has("text") and not p.has("pos") and not p.has("node"):
		out.node = target_name
	if not cover.is_empty():
		out.warning = (
			"%s took this click, not %s; move or hide it, or set its mouse_filter to ignore."
			% [cover, target_name]
		)
	return out


func drag(p: Dictionary) -> Variant:
	var from: Variant = _point(p, "pos")
	if typeof(from) == TYPE_DICTIONARY:
		return from
	var to: Variant = _point(p, "to")
	if typeof(to) == TYPE_DICTIONARY:
		return to
	var button: int = int(BUTTONS.get(str(p.get("button", "left")), MOUSE_BUTTON_LEFT))
	var steps: int = clampi(int(p.get("steps", 10)), 1, 300)
	_motion(from, Vector2.ZERO, 0)
	await _frames(1)
	_holds.send(_button_event(button, true, from, false), "button:%d" % button)
	await _frames(1)
	var last: Vector2 = from
	for i: int in range(1, steps + 1):
		var point: Vector2 = from.lerp(to, float(i) / steps)
		_motion(point, _to_window(point) - _to_window(last), 1 << (button - 1))
		last = point
		await _frames(1)
	_holds.send(_button_event(button, false, to, false), "button:%d" % button)
	await _frames(1)
	return {"dragged": [_vec_text(from), _vec_text(to)]}


func touch(p: Dictionary) -> Variant:
	var fingers: Array = []
	if p.has("fingers"):
		for f: Variant in p.fingers:
			if typeof(f) != TYPE_ARRAY or f.size() < 1 or f.size() > 2:
				return rt.err("Each finger is [pos] or [pos, to].")
			fingers.append({"pos": f[0], "to": f[1]} if f.size() == 2 else {"pos": f[0]})
	else:
		fingers.append(p)
	var starts: Array = []
	var ends: Array = []
	for f: Dictionary in fingers:
		var a: Variant = _point(f, "pos")
		if typeof(a) == TYPE_DICTIONARY:
			return a
		var b: Variant = a
		if f.has("to"):
			b = _point(f, "to")
			if typeof(b) == TYPE_DICTIONARY:
				return b
		starts.append(a)
		ends.append(b)
	var state: String = str(p.get("state", "tap"))
	var steps: int = clampi(int(p.get("steps", 10)), 1, 300)
	var moving: bool = starts != ends
	if state != "release":
		for i: int in starts.size():
			_holds.send(_touch_event(i, true, starts[i]), "touch:%d" % i)
		await _frames(1)
	if moving:
		for s: int in range(1, steps + 1):
			for i: int in starts.size():
				var ev: InputEventScreenDrag = InputEventScreenDrag.new()
				ev.index = i
				var prev: Vector2 = starts[i].lerp(ends[i], float(s - 1) / steps)
				var point: Vector2 = starts[i].lerp(ends[i], float(s) / steps)
				ev.position = _to_window(point)
				ev.relative = _to_window(point) - _to_window(prev)
				rt.inject(ev)
			await _frames(1)
	elif state == "tap":
		await _frames(1)
	if state != "press":
		for i: int in ends.size():
			_holds.send(_touch_event(i, false, ends[i]), "touch:%d" % i)
		await _frames(1)
	return {"touched": starts.map(_vec_text), "fingers": starts.size()}


func wheel(p: Dictionary) -> Variant:
	var at: Variant = _point(p, "pos")
	if typeof(at) == TYPE_DICTIONARY:
		return at
	var dy: int = int(p.get("dy", 0))
	if dy == 0:
		return rt.err("Pass dy: notches to scroll, positive down, negative up.")
	_motion(at, Vector2.ZERO, 0)
	for i: int in absi(dy):
		var b: MouseButton = MOUSE_BUTTON_WHEEL_DOWN if dy > 0 else MOUSE_BUTTON_WHEEL_UP
		rt.inject(_button_event(b, true, at, false))
		rt.inject(_button_event(b, false, at, false))
		await _frames(1)
	return {"scrolled": dy, "at": _vec_text(at)}


## Types text as key events with the character's unicode, so LineEdit/TextEdit insert it exactly.
func text(p: Dictionary) -> Variant:
	var content: String = str(p.get("text", ""))
	if content.is_empty() or content.length() > MAX_TEXT:
		return rt.err("Pass text of 1 to %d characters." % MAX_TEXT)
	var focus: String = ""
	if p.has("node"):
		var n: Variant = rt.find_node(str(p.node))
		if typeof(n) == TYPE_DICTIONARY:
			return n
		if not n is Control:
			return rt.err(
				(
					"%s is not a Control; text goes to a focused LineEdit, TextEdit or similar."
					% p.node
				)
			)
		var control: Control = n
		control.grab_focus()
		await _frames(1)
		if not control.has_focus():
			return rt.err(
				"%s could not take keyboard focus; is it visible and focus_mode not None?" % p.node
			)
		focus = str(p.node)
	for i: int in content.length():
		var c: String = content[i]
		var code: int = content.unicode_at(i)
		var press: InputEventKey = InputEventKey.new()
		press.pressed = true
		if SPECIAL_CHARS.has(c):
			press.keycode = SPECIAL_CHARS[c]
			press.physical_keycode = press.keycode
		else:
			press.unicode = code
			var plain: int = _plain_keycode(c)
			press.keycode = plain
			press.physical_keycode = plain
			press.key_label = plain
			press.shift_pressed = c != c.to_lower()
		rt.inject(press)
		var up: InputEventKey = press.duplicate()
		up.pressed = false
		rt.inject(up)
		if i % 16 == 15:
			await _frames(1)
	await _frames(1)
	var out: Dictionary = {"typed": content.length()}
	if not focus.is_empty():
		out.node = focus
		var control: Control = rt.find_node(focus)
		if "text" in control:
			out.text = str(control.get("text"))
	return out


## Releases everything this helper pressed and has not released (actions, keys, buttons, touches).
func release_all(_p: Dictionary) -> Variant:
	var released: Array[String] = _holds.release_all()
	await _frames(1)
	return {"released": released}


## Answers once the game has read the desktop input sent before this call. Godot reads it at the start
## of a frame, and this call can arrive later in the same frame.
func settle(_p: Dictionary) -> Variant:
	await _frames(1)
	return {"settled": true}


## Window pixel position of a viewport point, a node's center or the Control showing `text`, plus
## the process id (real desktop input).
func locate(p: Dictionary) -> Variant:
	var out: Dictionary = {"pid": OS.get_process_id()}
	if p.has("pos") or p.has("node") or p.has("text"):
		var at: Variant = _point(p, "pos")
		if typeof(at) == TYPE_DICTIONARY:
			return at
		var w: Vector2 = _to_window(at)
		out.x = roundi(w.x)
		out.y = roundi(w.y)
	var win: Window = rt.get_tree().root
	out.window = [win.size.x, win.size.y]
	return out


## With no filter include icon-only controls as well as text.
func find(p: Dictionary) -> Variant:
	var hits: Array = Controls.controls_with_text(
		rt.get_tree(), str(p.get("text", "")), true, not p.has("text")
	)
	var out: Array = []
	var offset: int = int(p.get("offset", 0))
	var end: int = offset + int(p.get("limit", 20))
	for c: Control in hits.slice(offset, end):
		var rect: Rect2 = Controls.visible_rect(c)
		var match_info: Dictionary = {
			"node": Game.label(rt.get_tree(), c),
			"type": c.get_class(),
			"text": Controls.shown_text(c),
			"rect": Value.to_text(Rect2(rect.position.snappedf(0.1), rect.size.snappedf(0.1))),
		}
		if c is BaseButton and (c as BaseButton).disabled:
			match_info.disabled = true
		if c.has_focus() and not p.has("text"):
			match_info.focused = true
		out.append(match_info)
	var result: Dictionary = {"matches": out, "total": hits.size()}
	if end < hits.size():
		result.next_offset = end
	return result


func _frames(count: int) -> void:
	for i: int in count:
		await rt.get_tree().process_frame


func _key_event(code: int, pressed: bool, mods: Array) -> InputEventKey:
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.key_label = code
	ev.pressed = pressed
	ev.ctrl_pressed = mods.has(KEY_CTRL)
	ev.shift_pressed = mods.has(KEY_SHIFT)
	ev.alt_pressed = mods.has(KEY_ALT)
	ev.meta_pressed = mods.has(KEY_META)
	if mods.is_empty() or mods == [KEY_SHIFT]:
		var label: String = OS.get_keycode_string(code)
		if label.length() == 1:
			ev.unicode = label.unicode_at(0) if ev.shift_pressed else label.to_lower().unicode_at(0)
		elif code == KEY_SPACE:
			ev.unicode = 32
	return ev


func _button_event(button: int, pressed: bool, at: Vector2, double: bool) -> InputEventMouseButton:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.double_click = double
	ev.factor = 1.0
	ev.position = _to_window(at)
	ev.global_position = ev.position
	if pressed:
		ev.button_mask = 1 << (button - 1)
	return ev


func _motion(at: Vector2, relative: Vector2, mask: int) -> void:
	var ev: InputEventMouseMotion = InputEventMouseMotion.new()
	ev.position = _to_window(at)
	ev.global_position = ev.position
	ev.relative = relative
	ev.button_mask = mask
	rt.inject(ev)


func _touch_event(index: int, pressed: bool, at: Vector2) -> InputEventScreenTouch:
	var ev: InputEventScreenTouch = InputEventScreenTouch.new()
	ev.index = index
	ev.pressed = pressed
	ev.position = _to_window(at)
	return ev


## Viewport (design resolution) coordinates to window pixels, which parse_input_event expects.
func _to_window(at: Vector2) -> Vector2:
	return rt.get_tree().root.get_final_transform() * at


## Keys of "Ctrl+Shift+S" as keycodes, modifiers first.
func _parse_combo(combo: String) -> Variant:
	if combo.is_empty():
		return rt.err('Pass key, e.g. "Space", "Enter", "A" or "Ctrl+S".')
	var out: Array = []
	var aliases: Dictionary = {
		"ctrl": KEY_CTRL,
		"control": KEY_CTRL,
		"shift": KEY_SHIFT,
		"alt": KEY_ALT,
		"meta": KEY_META,
		"cmd": KEY_META,
		"super": KEY_META,
		"esc": KEY_ESCAPE,
		"return": KEY_ENTER,
		"del": KEY_DELETE,
	}
	for part: String in combo.split("+"):
		var name: String = part.strip_edges()
		if name.is_empty() and combo.ends_with("+"):
			name = "Plus"
		var code: int = aliases.get(name.to_lower(), KEY_NONE)
		if code == KEY_NONE:
			code = OS.find_keycode_from_string(name)
		if code == KEY_NONE:
			return rt.err(
				(
					'Unknown key "%s"; use Godot key names like Space, Enter, Escape, A, F5, Left.'
					% name
				)
			)
		out.append(code)
	return out


func _plain_keycode(c: String) -> int:
	var upper: String = c.to_upper()
	if upper.length() == 1 and ((upper >= "A" and upper <= "Z") or (upper >= "0" and upper <= "9")):
		return upper.unicode_at(0)
	if c == " ":
		return KEY_SPACE
	return KEY_NONE


## The Control under the pointer when it keeps a click from `target`, else "". A target that ignores
## the mouse, such as a Label on a Button, leaves the click to what it is drawn on.
func _cover(target: Control) -> String:
	var hovered: Control = target.get_viewport().gui_get_hovered_control()
	if hovered == null or hovered == target or target.is_ancestor_of(hovered):
		return ""
	if target.mouse_filter == Control.MOUSE_FILTER_IGNORE and target.is_greater_than(hovered):
		return ""
	return Game.label(rt.get_tree(), hovered)


## A viewport point from `<key>`: a Vector2 literal, or a node path (its center); `pos` also
## falls back to the `node` parameter.
func _point(p: Dictionary, key: String) -> Variant:
	_target = null
	var raw: Variant = p.get(key)
	if raw == null and key == "pos" and p.has("node"):
		return _node_center(str(p.node))
	if raw == null and key == "pos" and p.has("text"):
		return _text_center(p.text)
	if raw == null:
		return rt.err(
			(
				'Pass %s as "Vector2(x, y)" in viewport pixels%s.'
				% [key, " or node" if key == "pos" else ", or a node path"]
			)
		)
	if typeof(raw) == TYPE_STRING and not str(raw).strip_edges().begins_with("Vector2"):
		return _node_center(str(raw))
	var parsed: Dictionary = Value.from_json(raw, TYPE_VECTOR2)
	if parsed.has("_error"):
		return rt.err(str(parsed._error))
	return parsed.value


## The center of the first visible Control that shows `text`, or an error.
func _text_center(text: Variant) -> Variant:
	var hits: Array = Controls.controls_with_text(rt.get_tree(), str(text))
	if hits.is_empty():
		return rt.err(
			(
				(
					'No visible Control shows the text "%s"; '
					+ 'godot_input {action: "find"} lists what is on screen.'
				)
				% text
			)
		)
	_target = hits[0]
	return Controls.visible_rect(hits[0]).get_center()


func _node_center(path: String) -> Variant:
	var n: Variant = rt.find_node(path)
	if typeof(n) == TYPE_DICTIONARY:
		return n
	if n is Control:
		var c: Control = n
		_target = c
		return c.get_global_transform_with_canvas() * (c.size / 2.0)
	if n is Node2D:
		var n2: Node2D = n
		return n2.get_global_transform_with_canvas().origin
	if n is Node3D:
		var cam: Camera3D = rt.get_viewport().get_camera_3d()
		if cam == null:
			return rt.err("No active Camera3D to project %s onto the screen." % path)
		return cam.unproject_position((n as Node3D).global_position)
	return rt.err("%s is not a Control, Node2D or Node3D, so it has no screen position." % path)


func _vec_text(v: Vector2) -> String:
	return Value.to_text(v.snappedf(0.01))
