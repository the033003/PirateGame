extends RefCounted
## Records the input events the game window receives and replays them with the original timing.
## Events are stored in viewport coordinates so a replay works at another window size.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const MAX_EVENTS := 20000

var rt: McpRuntimeCore
## Recording in progress: {start, events: [[ms, var_to_str(event)], ...]} or empty.
var _recording: Dictionary = {}


func methods() -> Dictionary:
	return {"input.record": record, "input.replay": replay}


## {op: "start"} records every input event the game window receives (real or injected);
## {op: "stop"} returns them as [[ms, event], ...] in viewport coordinates.
func record(p: Dictionary) -> Variant:
	var win: Window = rt.get_tree().root
	if str(p.get("op", "start")) == "start":
		_recording = {"start": Time.get_ticks_msec(), "events": []}
		if not win.window_input.is_connected(_on_window_input):
			win.window_input.connect(_on_window_input)
		return {"recording": true}
	if _recording.is_empty():
		return rt.err('Nothing is being recorded; start with godot_input {action: "record"}.')
	if win.window_input.is_connected(_on_window_input):
		win.window_input.disconnect(_on_window_input)
	var out: Dictionary = {
		"events": _recording.events,
		"seconds": snappedf((Time.get_ticks_msec() - int(_recording.start)) / 1000.0, 0.01),
	}
	_recording = {}
	return out


## {events: [[ms, event], ...]} -> re-sends them with the original timing, then releases anything
## the recording left pressed.
func replay(p: Dictionary) -> Variant:
	var events: Array = p.get("events", [])
	var to_window: Transform2D = rt.get_tree().root.get_final_transform()
	var parsed: Array = []
	for e: Variant in events:
		var ev: Variant = (
			str_to_var(str(e[1])) if typeof(e) == TYPE_ARRAY and e.size() == 2 else null
		)
		if not ev is InputEvent:
			return rt.err(
				"Recorded event %d is not an InputEvent; record the sequence again." % parsed.size()
			)
		parsed.append([int(e[0]), ev])
	var start: int = Time.get_ticks_msec()
	var held: Dictionary = {}
	for item: Array in parsed:
		while Time.get_ticks_msec() - start < item[0]:
			await rt.get_tree().process_frame
		var ev: InputEvent = (item[1] as InputEvent).xformed_by(to_window)
		if ev is InputEventMouse:
			(ev as InputEventMouse).global_position = (ev as InputEventMouse).position
		var id: String = rt.input_id(ev)
		if not id.is_empty():
			if ev.is_pressed():
				held[id] = ev
			else:
				held.erase(id)
		rt.inject(ev)
	for id: String in held:
		var up: InputEvent = held[id].duplicate()
		up.set("pressed", false)
		rt.inject(up)
	await _frames(1)
	return {
		"replayed": parsed.size(),
		"seconds": snappedf((Time.get_ticks_msec() - start) / 1000.0, 0.01),
		"released": held.size(),
	}


func _frames(count: int) -> void:
	for i: int in count:
		await rt.get_tree().process_frame


func _on_window_input(ev: InputEvent) -> void:
	if _recording.is_empty() or _recording.events.size() >= MAX_EVENTS:
		return
	var local: InputEvent = ev.xformed_by(rt.get_tree().root.get_final_transform().affine_inverse())
	_recording.events.append([Time.get_ticks_msec() - int(_recording.start), var_to_str(local)])
