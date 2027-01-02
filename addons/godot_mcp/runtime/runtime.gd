extends Node
## Godot MCP runtime helper (autoload "McpRuntime"). Active only in debug builds of the game.
## Games started by the editor talk through EngineDebugger messages; games launched by the MCP
## server connect back over WebSocket (GODOT_MCP_RUNTIME, GODOT_MCP_TOKEN, GODOT_MCP_RUN_ID).
## Handler modules live in runtime/handlers/*.gd: RefCounted with `var rt` and
## `func methods() -> Dictionary` mapping method names to Callables(params) -> Variant.

const Value := preload("res://addons/godot_mcp/core/value.gd")
const HANDLER_DIR := "res://addons/godot_mcp/runtime/handlers"
const DROP_MOUSE := "gui/common/drop_mouse_on_gui_input_disabled"
const HELLO_WAIT_MS := 8000
const CRASH_FILE := "res://.godot/mcp/game-crash.log"

var methods: Dictionary = {}
## {kind, msec} of the newest real (not agent) input event that reached the game window.
var last_real_input: Dictionary = {}
## While true (godot_input block), only agent input reaches the game's nodes.
var block_real_input: bool = false:
	set(on):
		block_real_input = on
		# Switching the viewport's input off normally drops mouse focus and hover, which would
		# break an agent click whenever a real event arrives between its press and release.
		if on and _drop_mouse == null:
			for event: InputEvent in _real_down.values():
				_undo_real(event)
			_real_down.clear()
			_drop_mouse = ProjectSettings.get_setting(DROP_MOUSE, true)
			ProjectSettings.set_setting(DROP_MOUSE, false)
		elif not on and _drop_mouse != null:
			ProjectSettings.set_setting(DROP_MOUSE, _drop_mouse)
			_drop_mouse = null
		get_tree().root.gui_disable_input = false
var _modules: Array = []
var _ws: WebSocketPeer
var _ws_hello_sent: bool = false
## Time (msec) after which the hello goes out even without a ready current scene (see _scene_ready).
var _hello_by: int = 0
var _queue: Array[Dictionary] = []
## The request being handled, or empty.
var _in_flight: Dictionary = {}
## Instance ids of input events the agent sent, to tell them from the developer's real input.
var _ours: Dictionary = {}
## Presses already down when the agent switches blocking on.
var _real_down: Dictionary = {}
var _drop_mouse: Variant = null


func _ready() -> void:
	if Engine.is_editor_hint() or not OS.is_debug_build():
		set_process(false)
		return
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_tree().root.window_input.connect(_on_window_input)
	_load_modules()
	var url: String = OS.get_environment("GODOT_MCP_RUNTIME")
	_hello_by = Time.get_ticks_msec() + HELLO_WAIT_MS
	if not url.is_empty():
		if OS.get_environment("GODOT_MCP_BACKGROUND") == "1":
			var win: Window = get_tree().root
			win.unfocusable = true
			win.position = Vector2i(-9999, -9999)
			win.mouse_passthrough = true
			# With VSync, desktops that skip windows nobody sees hold the game under one frame per second.
			if DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
				DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
				if Engine.max_fps == 0:
					Engine.max_fps = 60
		_ws = WebSocketPeer.new()
		_ws.inbound_buffer_size = 64 * 1024 * 1024
		_ws.outbound_buffer_size = 64 * 1024 * 1024
		_ws.connect_to_url(url)
	elif EngineDebugger.is_active():
		EngineDebugger.register_message_capture("mcp", _on_debugger_message)
		# A later game can get the pid that an old note names.
		DirAccess.remove_absolute(ProjectSettings.globalize_path(CRASH_FILE))
		await _scene_ready()
		_send({"event": "hello", "data": {"pid": OS.get_process_id()}})
	else:
		set_process(false)


func _process(_delta: float) -> void:
	if _ws != null:
		_ws.poll()
		var state: WebSocketPeer.State = _ws.get_ready_state()
		if state == WebSocketPeer.STATE_OPEN:
			if not _ws_hello_sent and (_has_ready_scene() or Time.get_ticks_msec() > _hello_by):
				_ws_hello_sent = true
				var hello: Dictionary = {
					"method": "hello",
					"params":
					{
						"token": OS.get_environment("GODOT_MCP_TOKEN"),
						"run_id": OS.get_environment("GODOT_MCP_RUN_ID"),
						"pid": OS.get_process_id(),
					},
				}
				_ws.send_text(JSON.stringify(hello))
			while _ws.get_available_packet_count() > 0:
				_receive(_ws.get_packet().get_string_from_utf8())
		elif state == WebSocketPeer.STATE_CLOSED:
			_ws = null
	if _in_flight.is_empty() and not _queue.is_empty():
		_run_next()


## The server reads the output of the games it starts itself, but not of the editor's.
func _notification(what: int) -> void:
	if what == NOTIFICATION_CRASH and _ws == null and EngineDebugger.is_active():
		var snippet: GDScript = load(HANDLER_DIR.path_join("exec.gd"))
		snippet.call("note_crash", CRASH_FILE)


func _exit_tree() -> void:
	if EngineDebugger.is_active() and EngineDebugger.has_capture("mcp"):
		EngineDebugger.unregister_message_capture("mcp")
	if _ws != null:
		_ws.close()


## Sends an input event as the agent (see _on_window_input for how real input is kept out).
func inject(ev: InputEvent) -> void:
	if _ours.size() > 1000:
		_ours.clear()
	_ours[ev.get_instance_id()] = true
	Input.parse_input_event(ev)


## "mouse motion 0.4 s ago" when the developer's real input reached the game in the last
## `seconds`, else "".
func real_input_note(seconds: float) -> String:
	if last_real_input.is_empty():
		return ""
	var ago: float = (Time.get_ticks_msec() - int(last_real_input.msec)) / 1000.0
	if ago > seconds:
		return ""
	return (
		"%s %.1f s ago (the developer's, not godot_input; godot_input block keeps it out)"
		% [last_real_input.kind, ago]
	)


## Pushes an event to the MCP server: {event, data}.
func emit_event(event: String, data: Dictionary = {}) -> void:
	_send({"event": event, "data": data})


func err(message: String) -> Dictionary:
	return {"_error": message}


func out(value: Variant) -> Variant:
	return Value.to_json(value)


## Waits for the next drawn frame. In low-processor mode (an idle editor, or a game that enables
## it) Godot draws only when something changed, so a plain wait on frame_post_draw can hang. A
## headless game, a minimized window or a stopped render loop draws nothing: a process frame then.
func drawn_frame() -> void:
	if not DisplayServer.window_can_draw() or not RenderingServer.render_loop_enabled:
		await get_tree().process_frame
		return
	var low: bool = OS.low_processor_usage_mode
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	OS.low_processor_usage_mode = low


## Node by path: absolute (/root/Main/X), relative to the current scene (UI/HUD/Score), or "." for
## it.
func find_node(path: String) -> Variant:
	var tree: SceneTree = get_tree()
	var scene: Node = tree.current_scene
	if path.is_empty() or path == ".":
		return scene if scene != null else err("The game has no current scene.")
	var found: Node = null
	if path.begins_with("/"):
		found = tree.root.get_node_or_null(NodePath(path))
	elif scene != null:
		found = scene.get_node_or_null(NodePath(path))
		if found == null:
			found = tree.root.get_node_or_null(NodePath(path))
	if found == null:
		return err(
			(
				'Node "%s" not found in the running game; godot_game {action: "tree"} lists nodes.'
				% path
			)
		)
	return found


## The hello means the game can be inspected, so it waits until the current scene exists and has
## run _ready (the main scene is added after the autoloads). A game may never set one, so at most
## 8 s: the server drops a connection that sends no hello within 10 s.
func _scene_ready() -> void:
	var deadline: int = Time.get_ticks_msec() + HELLO_WAIT_MS
	while not _has_ready_scene() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


func _has_ready_scene() -> bool:
	var scene: Node = get_tree().current_scene
	return scene != null and scene.is_node_ready()


## The window announces every event right before it hands it to the nodes. While real input is
## blocked, the viewport's input is switched off for the developer's events and on for the
## agent's, so only the agent's reach the game.
func _on_window_input(ev: InputEvent) -> void:
	var root: Window = get_tree().root
	var id: String = input_id(ev)
	var down: bool = ev.is_pressed()
	if ev is InputEventJoypadButton:
		id = "joy:%d:%d" % [ev.device, (ev as InputEventJoypadButton).button_index]
	elif ev is InputEventJoypadMotion:
		id = "axis:%d:%d" % [ev.device, (ev as InputEventJoypadMotion).axis]
		down = (ev as InputEventJoypadMotion).axis_value != 0.0
	if _ours.erase(ev.get_instance_id()):
		_real_down.erase(id)
		if block_real_input:
			root.gui_disable_input = false
		return
	if ev.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if block_real_input:
		root.gui_disable_input = true
		_undo_real(ev)
	elif not id.is_empty():
		if down:
			_real_down[id] = ev
		else:
			_real_down.erase(id)
	var kind: String = "key"
	if ev is InputEventMouseMotion:
		kind = "mouse motion"
	elif ev is InputEventMouseButton:
		kind = "mouse button"
	elif ev is InputEventJoypadButton or ev is InputEventJoypadMotion:
		kind = "gamepad"
	elif ev is InputEventScreenTouch or ev is InputEventScreenDrag:
		kind = "touch"
	elif not ev is InputEventKey:
		kind = ev.get_class()
	last_real_input = {"kind": kind, "msec": Time.get_ticks_msec()}


func input_id(ev: InputEvent) -> String:
	if ev is InputEventKey:
		return (
			"key:%d" % maxi((ev as InputEventKey).keycode, (ev as InputEventKey).physical_keycode)
		)
	if ev is InputEventMouseButton:
		return "button:%d" % (ev as InputEventMouseButton).button_index
	if ev is InputEventAction:
		return "action:" + (ev as InputEventAction).action
	if ev is InputEventScreenTouch:
		return "touch:%d" % (ev as InputEventScreenTouch).index
	return ""


## Input has already counted a real event in its polled state (is_action_pressed, is_key_pressed,
## …) when the window announces it, so a blocked press is undone with its release before game code
## runs. The release comes back here as real input and is blocked from the nodes the same way. The
## press's frame stays recorded, so is_action_just_pressed (and just_released) still see it once.
func _undo_real(ev: InputEvent) -> void:
	var undo: InputEvent = null
	if (
		(ev is InputEventKey or ev is InputEventMouseButton or ev is InputEventJoypadButton)
		and ev.is_pressed()
	):
		undo = ev.duplicate()
		undo.set("pressed", false)
		undo.set("echo", false)
		undo.set("double_click", false)
	elif ev is InputEventJoypadMotion and (ev as InputEventJoypadMotion).axis_value != 0.0:
		undo = ev.duplicate()
		(undo as InputEventJoypadMotion).axis_value = 0.0
	if undo != null:
		Input.parse_input_event(undo)


func _load_modules() -> void:
	for file: String in DirAccess.get_files_at(HANDLER_DIR):
		file = file.trim_suffix(".remap")
		if not file.ends_with(".gd"):
			continue
		var script: Script = load(HANDLER_DIR.path_join(file))
		if script == null or not script.can_instantiate():
			push_error("Godot MCP runtime: %s failed to load." % file)
			continue
		var module: Object = script.new()
		module.set("rt", self)
		if module.has_method("setup"):
			module.setup()
		methods.merge(module.methods(), true)
		_modules.append(module)


func _on_debugger_message(message: String, data: Array) -> bool:
	if message.trim_prefix("mcp:") == "request" and data.size() > 0:
		_receive(str(data[0]))
	return true


func _receive(text: String) -> void:
	var msg: Variant = Value.parse_message(text)
	if typeof(msg) != TYPE_DICTIONARY:
		return
	var params: Dictionary = (
		msg.get("params", {}) if typeof(msg.get("params")) == TYPE_DICTIONARY else {}
	)
	if msg.get("method") == "request.cancel":
		_cancel(params.get("id"))
		return
	if not msg.has("id"):
		return
	_queue.append({"id": msg.id, "method": str(msg.get("method", "")), "params": params})


## The caller gave up waiting for request `id`. Answering at once tells it that the game still runs,
## and later requests no longer wait behind a handler that may never return.
func _cancel(id: Variant) -> void:
	var error: String = ""
	if _in_flight.get("id") == id:
		error = (
			(
				"%s did not finish in time and may still be running, because GDScript cannot be "
				+ "stopped; check what it waits for before retrying."
			)
			% _in_flight.method
		)
		_in_flight = {}
	for request: Dictionary in _queue:
		if request.id == id:
			error = "%s did not start in time behind an earlier call; retry it." % request.method
			_queue.erase(request)
			break
	if not error.is_empty():
		_send({"id": id, "error": error})


func _run_next() -> void:
	var request: Dictionary = _queue.pop_front()
	_in_flight = request
	var reply: Dictionary = {"id": request.id}
	if not methods.has(request.method):
		reply.error = (
			"The game's runtime helper has no method %s; reinstall the addon with `godot-mcp install`."
			% request.method
		)
	else:
		var result: Variant = await methods[request.method].call(request.params)
		# Handlers never return null on purpose; null means the handler hit a script error.
		if result == null:
			reply.error = (
				"The game hit a script error in %s; godot_logs has the details." % request.method
			)
		elif typeof(result) == TYPE_DICTIONARY and result.has("_error"):
			reply.error = str(result._error)
		else:
			reply.result = result
	# A cancelled request has had its answer, and another may be running by now.
	if is_same(_in_flight, request):
		_in_flight = {}
		_send(reply)


func _send(msg: Dictionary) -> void:
	var text: String = JSON.stringify(msg, "", false, true)
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(text)
	elif EngineDebugger.is_active():
		EngineDebugger.send_message("mcp:event" if msg.has("event") else "mcp:response", [text])
