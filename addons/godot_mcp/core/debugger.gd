@tool
extends EditorDebuggerPlugin
## Talks to the runtime autoload of games started by the editor, through EngineDebugger messages:
## "mcp:request" [json] to the game, "mcp:response" [json] and "mcp:event" [json] back.

signal response_received(id: int, msg: Dictionary)
## (session_id, event, data) for events pushed by a game, plus "started"/"stopped" lifecycle.
signal game_event(session_id: int, event: String, data: Dictionary)

const Snippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const STACK_WAIT_MS := 1500
const CANCEL_WAIT_MS := 2000

var _states: Dictionary = {}  # session_id -> "started" | "stopped" | "breaked"
var _ready_sessions: Dictionary = {}  # session_id -> the game's process id, once the runtime said hello
## session_id -> {reason, can_debug, stack: [{file, line, function}]} while it is stopped.
var _breaks: Dictionary = {}
var _hooked: Dictionary = {}  # session_id -> the ScriptEditorDebugger whose signals we listen to
var _next_id: int = 1


func _has_capture(prefix: String) -> bool:
	return prefix == "mcp"


func _capture(message: String, data: Array, session_id: int) -> bool:
	var msg: Variant = Value.parse_message(str(data[0])) if data.size() > 0 else {}
	if typeof(msg) != TYPE_DICTIONARY:
		return true
	match message:
		"mcp:response":
			response_received.emit(int(msg.get("id", -1)), msg)
		"mcp:event":
			var event: String = str(msg.get("event", ""))
			if event == "hello":
				_ready_sessions[session_id] = int(msg.data.pid)
			game_event.emit(session_id, event, msg.get("data", {}))
	return true


func _setup_session(session_id: int) -> void:
	var session: EditorDebuggerSession = get_session(session_id)
	_states[session_id] = "stopped"
	_hook.call_deferred(session_id)
	session.started.connect(
		func() -> void:
			_states[session_id] = "started"
			_ready_sessions.erase(session_id)
			_breaks.erase(session_id)
			_hook(session_id)
			game_event.emit(session_id, "started", {})
	)
	session.stopped.connect(
		func() -> void:
			_states[session_id] = "stopped"
			_ready_sessions.erase(session_id)
			game_event.emit(session_id, "stopped", {})
	)
	session.breaked.connect(
		func(_can_debug: bool) -> void:
			_states[session_id] = "breaked"
			game_event.emit(session_id, "breaked", {})
	)
	session.continued.connect(
		func() -> void:
			_states[session_id] = "started"
			_breaks.erase(session_id)
			game_event.emit(session_id, "continued", {})
	)


## Why a session is stopped: {reason, can_debug, stack: ["function (file:line)"], file, line}.
func break_info(session_id: int) -> Dictionary:
	var info: Dictionary = _breaks.get(session_id, {})
	if info.is_empty():
		return {}
	var stack: Array = _stack(session_id)
	var out: Dictionary = {"reason": str(info.reason), "can_debug": bool(info.can_debug), "stack": []}
	for frame: Dictionary in stack:
		out.stack.append(
			(
				"%s (%s:%d)"
				% [frame.get("function", "?"), frame.get("file", "?"), int(frame.get("line", 0))]
			)
		)
	if not stack.is_empty():
		out.file = str(stack[0].get("file", ""))
		out.line = int(stack[0].get("line", 0))
	return out


## The stack of a break arrives a little after the break itself (over a second later on 4.4).
func wait_stack(session_id: int) -> void:
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var deadline: int = Time.get_ticks_msec() + STACK_WAIT_MS
	while (
		state(session_id) == "breaked"
		and _stack(session_id).is_empty()
		and Time.get_ticks_msec() < deadline
	):
		await tree.process_frame


## One sentence on why the game is stopped, for refusals.
func paused_text(session_id: int) -> String:
	var info: Dictionary = break_info(session_id)
	if info.is_empty():
		return 'The game is paused at a breakpoint; continue it with godot_debug {action: "continue"}.'
	var where: String = " at %s:%d" % [info.file, info.line] if info.has("file") else ""
	if info.can_debug:
		return (
			'The game is paused at a breakpoint%s; continue it with godot_debug {action: "continue"}.'
			% where
		)
	return (
		(
			"The game is stopped on a script error%s: %s "
			+ 'Continue it with godot_debug {action: "continue"} or stop the run.'
		)
		% [where, _sentence(info.reason)]
	)


## Resumes a stopped game through the editor's debugger, as its Continue button does.
func continue_game(session_id: int) -> bool:
	var session: EditorDebuggerSession = get_session(session_id)
	if session == null or state(session_id) != "breaked":
		return false
	session.send_message("continue", [])
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	var deadline: int = Time.get_ticks_msec() + 3000
	while state(session_id) == "breaked" and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	return state(session_id) != "breaked"


## Newest active session, or -1.
func newest_session() -> int:
	var ids: Array[int] = active_sessions()
	return ids[-1] if not ids.is_empty() else -1


## Debugger sessions with a running game, oldest first.
func active_sessions() -> Array[int]:
	var ids: Array[int] = []
	ids.assign(_states.keys().filter(func(id: int) -> bool: return _states[id] != "stopped"))
	ids.sort()
	return ids


func is_ready(session_id: int) -> bool:
	return _ready_sessions.has(session_id)


## Process id of a ready game, else 0.
func pid(session_id: int) -> int:
	return _ready_sessions.get(session_id, 0)


func state(session_id: int) -> String:
	return _states.get(session_id, "stopped")


## Sends a request to the game's runtime and waits for the reply. Returns the result or an error
## dict.
func call_game(
	session_id: int, method: String, params: Dictionary, timeout_ms: int = 60000
) -> Variant:
	if session_id < 0:
		session_id = newest_session()
		if session_id < 0:
			return {
				"_error": "No game started from the editor is running; start one with godot_run.",
			}
	if state(session_id) == "breaked":
		await wait_stack(session_id)
		return {"_error": paused_text(session_id)}
	var session: EditorDebuggerSession = get_session(session_id)
	if session == null or not session.is_active():
		return {"_error": "That game is no longer running."}
	# A file godot_exec runs is on the stack under its own path (Godot 4.6+), not under SNIPPET_DIR.
	var own_file: String = str(params.file) if method == "exec" and params.has("file") else ""
	if method == "ext.call":
		own_file = "res://mcp/commands.gd"
	var id: int = _next_id
	_next_id += 1
	var reply: Dictionary = {}
	var on_response: Callable = func(rid: int, msg: Dictionary) -> void:
		if rid == id:
			reply.merge(msg)
	var send: Callable = func(msg: Dictionary) -> void:
		session.send_message("mcp:request", [JSON.stringify(msg, "", false, true)])
	response_received.connect(on_response)
	send.call({"id": id, "method": method, "params": params})
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	var cancelled: bool = false
	var tree: SceneTree = Engine.get_main_loop() as SceneTree
	while reply.is_empty() and session.is_active():
		if Time.get_ticks_msec() >= deadline:
			if cancelled:
				break
			# A game that still runs answers this at once and is free for the next call.
			cancelled = true
			deadline += CANCEL_WAIT_MS
			send.call({"method": "request.cancel", "params": {"id": id}})
		if state(session_id) == "breaked":
			# A runtime error in a snippet's own call chain stops the game under the debugger; resume
			# it so the snippet returns its error instead of leaving the game stopped.
			if (
				not await _snippet_error_break(session_id, own_file)
				or not await continue_game(session_id)
			):
				break
		await tree.process_frame
	response_received.disconnect(on_response)
	if reply.is_empty():
		return _no_reply_error(session_id, session, method, timeout_ms)
	if reply.has("error"):
		return {"_error": str(reply.error)}
	return reply.get("result")


## The editor's own debugger panel of a session knows why the game stopped (the error text and
## stack), which EditorDebuggerSession does not expose; listen to its signals.
func _hook(session_id: int) -> void:
	var panels: Array[Node] = EditorInterface.get_base_control().find_children(
		"*", "ScriptEditorDebugger", true, false
	)
	if session_id >= panels.size() or _hooked.get(session_id) == panels[session_id]:
		return
	var panel: Node = panels[session_id]
	_hooked[session_id] = panel
	panel.connect(
		"breaked",
		func(really: bool, can_debug: bool, reason: String, _has_stack: bool) -> void:
			if really:
				_breaks[session_id] = {"reason": reason, "can_debug": can_debug, "stack": []}
			else:
				_breaks.erase(session_id)
	)
	# Godot 4.4's panel has no stack_dump signal; _stack() reads its stack tree instead.
	if panel.has_signal("stack_dump"):
		panel.connect(
			"stack_dump",
			func(stack: Array) -> void:
				if _breaks.has(session_id):
					_breaks[session_id].stack = stack
		)


## Frames ({file, line, function}) of a stopped session: from the stack_dump signal, or from the
## rows of the debugger panel's stack tree, whose metadata holds the same.
func _stack(session_id: int) -> Array:
	var info: Dictionary = _breaks.get(session_id, {})
	if info.is_empty():
		return []
	if not info.stack.is_empty():
		return info.stack
	var panel: Node = _hooked.get(session_id)
	if panel == null or not is_instance_valid(panel):
		return []
	for tree: Tree in panel.find_children("*", "Tree", true, false):
		var item: TreeItem = tree.get_root().get_first_child() if tree.get_root() != null else null
		var frames: Array = []
		while (
			item != null
			and typeof(item.get_metadata(0)) == TYPE_DICTIONARY
			and (item.get_metadata(0) as Dictionary).has("line")
		):
			frames.append(item.get_metadata(0))
			item = item.get_next()
		if not frames.is_empty():
			return frames
	return []


func _sentence(text: String) -> String:
	text = text.strip_edges()
	return text if text.ends_with(".") else text + "."


## The error for a request the game did not answer before `timeout_ms`.
func _no_reply_error(
	session_id: int, session: EditorDebuggerSession, method: String, timeout_ms: int
) -> Dictionary:
	# A breakpoint or error hit while handling the request (e.g. input that runs the code under
	# debug).
	if state(session_id) == "breaked":
		var info: Dictionary = break_info(session_id)
		if info.is_empty() or info.can_debug:
			return {
				"_error":
				(
					(
						"The game stopped at a breakpoint while handling %s%s; "
						+ 'inspect it with godot_debug {action: "wait"}, then continue.'
					)
					% [method, " (%s:%d)" % [info.file, info.line] if info.has("file") else ""]
				),
			}
		return {
			"_error":
			(
				(
					"The game stopped on a script error while handling %s%s: %s "
					+ 'Continue it with godot_debug {action: "continue"} or stop the run.'
				)
				% [
					method,
					" at %s:%d" % [info.file, info.line] if info.has("file") else "",
					_sentence(info.reason),
				]
			),
		}
	if not session.is_active():
		return {"_error": "The game stopped before answering %s." % method}
	return {
		"_error":
		(
			"The game did not answer %s within %d s; it may be frozen or at a breakpoint."
			% [method, timeout_ms / 1000]
		),
	}


## True when the session stopped on an error (not a breakpoint) with a snippet (or `own_file`) on
## the stack. The stack arrives just after the break, so wait for it briefly.
func _snippet_error_break(session_id: int, own_file: String) -> bool:
	await wait_stack(session_id)
	var info: Dictionary = _breaks.get(session_id, {})
	if info.is_empty() or bool(info.can_debug):
		return false
	return _stack(session_id).any(
		func(frame: Dictionary) -> bool:
			var file: String = str(frame.get("file", ""))
			return Snippet.is_snippet_file(file) or (not own_file.is_empty() and file == own_file)
	)
