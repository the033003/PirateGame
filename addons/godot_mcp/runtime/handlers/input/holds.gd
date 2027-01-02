extends RefCounted
## Ownership of synthetic presses and completion of timed releases.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")

var rt: McpRuntimeCore
## "action:<name>", "key:<code>", "button:<index>", "touch:<index>" -> press event.
var _held: Dictionary[String, InputEvent] = {}
var _timed: Dictionary[String, TimedHold] = {}


func send(event: InputEvent, id: String) -> void:
	var hold: TimedHold = _timed.get(id)
	if hold != null:
		_timed.erase(id)
		_interrupt(hold)
	if event.is_pressed():
		_held[id] = event
	else:
		_held.erase(id)
	rt.inject(event)


func release_all() -> Array[String]:
	var released: Array = _held.keys()
	for id: String in released:
		var event: InputEvent = _held[id].duplicate()
		event.set("pressed", false)
		send(event, id)
	return released


## Uses real time even when the game is paused or slowed.
func schedule(releases: Dictionary[String, InputEvent], seconds: float, token: String) -> void:
	var hold: TimedHold = TimedHold.new()
	hold.releases = releases
	hold.token = token
	for id: String in releases:
		_timed[id] = hold
	# A SceneTreeTimer can count time from the frame before the hold began.
	var deadline: int = Time.get_ticks_usec() + ceili(seconds * 1_000_000.0)
	await rt.get_tree().create_timer(seconds, true, false, true).timeout
	while Time.get_ticks_usec() < deadline:
		await rt.get_tree().process_frame
	var completed: String = hold.token
	hold.token = ""
	_release(hold)
	if not completed.is_empty():
		await rt.get_tree().process_frame
		rt.emit_event("input.hold_finished", {"token": completed, "released": true})


func cancel(token: String) -> void:
	if token.is_empty():
		return
	for hold: TimedHold in _timed.values():
		if hold.token == token:
			_interrupt(hold)
			_release(hold)
			return


func _interrupt(hold: TimedHold) -> void:
	if not hold.token.is_empty():
		rt.emit_event("input.hold_finished", {"token": hold.token, "released": false})
		hold.token = ""


func _release(hold: TimedHold) -> void:
	for id: String in hold.releases:
		# A newer press may own one key of an older chord while the rest are still held.
		if _timed.get(id) != hold:
			continue
		_timed.erase(id)
		var event: InputEvent = hold.releases[id]
		if event is InputEventKey:
			_update_modifiers(event)
		send(event, id)


func _update_modifiers(event: InputEventKey) -> void:
	# A modifier already released by a newer chord must not appear down on this release.
	event.ctrl_pressed = event.ctrl_pressed and _held.has("key:%d" % KEY_CTRL)
	event.shift_pressed = event.shift_pressed and _held.has("key:%d" % KEY_SHIFT)
	event.alt_pressed = event.alt_pressed and _held.has("key:%d" % KEY_ALT)
	event.meta_pressed = event.meta_pressed and _held.has("key:%d" % KEY_META)


class TimedHold:
	var releases: Dictionary[String, InputEvent]
	var token: String
