extends RefCounted
## Forwards the game's output (print, push_error/push_warning with script backtraces) as "log"
## events, for games started by the editor whose stdout the MCP server cannot read. Needs
## OS.add_logger (Godot 4.5+). Games launched by the server are read from stdout/stderr instead.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")

## Compiled at runtime so the addon still parses on engines without the Logger class.
const LOGGER_SOURCE := (
	"""extends Logger

var mutex: Mutex = Mutex.new()
var items: Array = []


func _log_message(message: String, error: bool) -> void:
	mutex.lock()
	items.append({"level": "error" if error else "info", "text": message.trim_suffix("\\n")})
	mutex.unlock()


func _log_error(function: String, file: String, line: int, code: String, rationale: String, """
	+ """_editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	var stack: Array = []
	for bt: ScriptBacktrace in script_backtraces:
		for i: int in bt.get_frame_count():
			stack.append("%s (%s:%d)" % [bt.get_frame_function(i), bt.get_frame_file(i), """
	+ """bt.get_frame_line(i)])
	var text: String = rationale if not rationale.is_empty() else code
	var entry: Dictionary = {"level": "warning" if error_type == 1 else "error", "text": text}
	if stack.is_empty():
		stack.append("%s (%s:%d)" % [function, file, line])
	entry.stack = stack
	mutex.lock()
	items.append(entry)
	mutex.unlock()


func take() -> Array:
	mutex.lock()
	var out: Array = items
	items = []
	mutex.unlock()
	return out
"""
)

var rt: McpRuntimeCore
var _logger: Object


func methods() -> Dictionary:
	return {}


func setup() -> void:
	if not OS.get_environment("GODOT_MCP_RUNTIME").is_empty() or not EngineDebugger.is_active():
		return
	if not ClassDB.class_exists("Logger") or not OS.has_method("add_logger"):
		return
	var script: GDScript = GDScript.new()
	script.source_code = LOGGER_SOURCE
	if script.reload() != OK:
		return
	_logger = script.new()
	OS.call("add_logger", _logger)
	rt.get_tree().process_frame.connect(_flush)
	rt.tree_exiting.connect(_remove)


func _flush() -> void:
	if _logger == null:
		return
	var entries: Array = _logger.call("take")
	if not entries.is_empty():
		rt.emit_event("log", {"entries": entries})


func _remove() -> void:
	_flush()
	# The debugger peer sends its queue from a thread every few ms and drops what is left when the
	# game exits, so a game that prints and quits at once would lose its last lines.
	OS.delay_msec(30)
	if OS.has_method("remove_logger"):
		OS.call("remove_logger", _logger)
	_logger = null
