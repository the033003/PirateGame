@tool
extends RefCounted
## Script function costs of a game started from the editor: turns on the engine's "servers"
## profiler for that debugger session and reads the frames it sends to the editor.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

var ctx: McpContext


func methods() -> Dictionary:
	return {"perf.functions": functions}


func functions(p: Dictionary) -> Variant:
	var session_id: int = int(p.get("session", -1))
	var ids: Array[int] = ctx.debugger.active_sessions()
	if session_id < 0 and not ids.is_empty():
		session_id = ids[-1]
	if not ids.has(session_id):
		return ctx.err("No game started from the editor is running in that debugger session.")
	var debuggers: Array[Node] = EditorInterface.get_base_control().find_children(
		"*", "ScriptEditorDebugger", true, false
	)
	if session_id >= debuggers.size():
		return ctx.err("The editor's debugger for session %d was not found." % session_id)
	var debugger: Node = debuggers[session_id]
	var wanted: int = clampi(int(p.get("frames", 120)), 1, 5000)
	var state: Dictionary = {"frames": 0, "names": {}, "stats": {}}
	var on_data: Callable = func(message: String, data: Array) -> void:
		if message == "servers:function_signature" and data.size() >= 2:
			state.names[int(data[1])] = str(data[0])
		elif message == "servers:profile_frame" and data.size() > 0 and state.frames < wanted:
			state.frames += 1
			_add_frame(state.stats, data[0] if data[0] is Array else data)
	debugger.connect("debug_data", on_data)
	var session: EditorDebuggerSession = ctx.debugger.get_session(session_id)
	session.toggle_profiler("servers", true, [[128, false]])
	var deadline: int = Time.get_ticks_msec() + 10000 + wanted * 100
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	while state.frames < wanted and Time.get_ticks_msec() < deadline and session.is_active():
		await tree.process_frame
	if session.is_active():
		session.toggle_profiler("servers", false, [])
	debugger.disconnect("debug_data", on_data)
	if state.frames == 0:
		return ctx.err("The game sent no profiler frames; is it paused at a breakpoint?")
	var rows: Array = []
	for sig: int in state.stats:
		var s: Dictionary = state.stats[sig]
		var signature: String = str(state.names.get(sig, "#%d" % sig))
		# Leave out the MCP runtime helper and exec snippets: they are the measurement, not the game.
		if signature.begins_with("res://addons/godot_mcp/") or signature.begins_with("gdscript://"):
			continue
		var row: Dictionary = {
			"function": _pretty(signature),
			"calls": s.calls,
			"self_ms": snappedf(s.self * 1000.0, 0.001),
			"total_ms": snappedf(s.total * 1000.0, 0.001),
		}
		rows.append(row)
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.self_ms > b.self_ms)
	return {"frames": state.frames, "functions": rows.slice(0, int(p.get("limit", 15)))}


## Layout of a "servers:profile_frame" array: frame, 5 times, server count, (name, n, n values)...,
## then 5 values per script function: signature id, calls, self, total, internal seconds.
func _add_frame(stats: Dictionary, frame: Array) -> void:
	var i: int = 6
	if frame.size() <= i:
		return
	var servers: int = int(frame[i])
	i += 1
	for _s: int in servers:
		i += 2 + int(frame[i + 1])
	if i >= frame.size():
		return
	var values: int = int(frame[i])
	i += 1
	var end: int = mini(i + values, frame.size())
	while i + 4 < end:
		var sig: int = int(frame[i])
		var s: Dictionary = stats.get(sig, {"calls": 0, "self": 0.0, "total": 0.0})
		s.calls += int(frame[i + 1])
		s.self += float(frame[i + 2])
		s.total += float(frame[i + 3])
		stats[sig] = s
		i += 5


## "res://main.gd::12::_process" -> "res://main.gd:12 _process"
func _pretty(signature: String) -> String:
	var parts: PackedStringArray = signature.split("::")
	return "%s:%s %s" % [parts[0], parts[1], parts[2]] if parts.size() == 3 else signature
