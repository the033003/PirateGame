@tool
extends RefCounted
## Runs GDScript snippets and script files (godot_exec) in the game, and holds the compiler and
## output capture that editor/exec.gd shares. @tool because the editor calls the static helpers too.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")

const MAX_OUTPUT := 4000
const MAX_ENTRIES := 2000
const WARNING_SETTINGS := "debug/gdscript/warnings/"
## Compiled snippets get a path here (never written to disk), so their errors can be told apart
## from those of scripts they load, and a debugger break inside one is recognised as the snippet's.
const SNIPPET_DIR := "res://.godot/mcp/exec/"
## Editor messages that say nothing about the snippet that happened to run while they were logged.
const NOISE := [
	"Task 'update_scripts_classes' already exists",
	"Too many instances using shader instance variables",
	"instance_buffer_pos.has(p_instance)",
	"Cannot save GDScript file '" + SNIPPET_DIR,
]
## A comment, or a string in single, double or tripled quotes. A backslash keeps the next quote from
## ending the string, also in raw strings.
const COMMENT_OR_STRING := r"""(?s)#[^\n]*|("{3}|'{3}|"|')(?:\\.|(?!\1)[^\\])*+\1"""
const GAME_TYPES := {"tree": "SceneTree", "scene": "Node", "root": "Window"}

## Logger source, compiled at run time because the Logger class only exists on Godot 4.5+ and
## the addon must still parse on 4.4. Loggers are called from any thread, hence the mutex.
const LOGGER_SOURCE := (
	(
		"""extends Logger

var mutex: Mutex = Mutex.new()
var entries: Array = []
var seq: int = 0
## Set once Godot's crash handler runs (note_crash): later lines are appended there.
var crash_file: String = ""


func _log_message(message: String, error: bool) -> void:
	_add({"kind": "stderr" if error else "out", "text": message.trim_suffix("\\n")})


func _log_error(function: String, file: String, line: int, code: String, rationale: String, """
		+ """_editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
	var kinds: Array = ["error", "warning", "script", "shader"]
	var frames: Array = []
	for bt: ScriptBacktrace in script_backtraces:
		for i: int in mini(bt.get_frame_count(), 8):
			frames.append([bt.get_frame_file(i), bt.get_frame_line(i)])
	_add({
		"kind": kinds[error_type] if error_type < kinds.size() else "error",
		"text": rationale if not rationale.is_empty() else code,
		"file": file,
		"line": line,
		"function": function,
		"frames": frames,
	})


func _add(entry: Dictionary) -> void:
	mutex.lock()
	seq += 1
	entry.seq = seq
	entry.t = Time.get_ticks_msec()
	entries.append(entry)
	if entries.size() > %d:
		entries.pop_front()
	if not crash_file.is_empty():
		var f: FileAccess = FileAccess.open(crash_file, FileAccess.READ_WRITE)
		if f != null:
			f.seek_end()
			f.store_line(str(entry.text))
			f.close()
	mutex.unlock()


func since(cursor: int) -> Array:
	mutex.lock()
	var out: Array = []
	for entry: Dictionary in entries:
		if entry.seq > cursor:
			out.append(entry.duplicate())
	mutex.unlock()
	return out


func cursor() -> int:
	mutex.lock()
	var value: int = seq
	mutex.unlock()
	return value
"""
	)
	% MAX_ENTRIES
)

static var _logger: Object = null
static var _counter: int = 0
static var _warnings_off: String = ""

var rt: McpRuntimeCore


## True for a stack frame file that belongs to a compiled snippet.
static func is_snippet_file(file: String) -> bool:
	return file.begins_with(SNIPPET_DIR)


## The process-wide output logger, created on first use; null before Godot 4.5.
static func logger() -> Object:
	if _logger != null:
		return _logger
	if not ClassDB.class_exists("Logger") or not OS.has_method("add_logger"):
		return null
	var script: GDScript = GDScript.new()
	script.source_code = LOGGER_SOURCE
	if script.reload() != OK:
		return null
	_logger = script.new()
	OS.call("add_logger", _logger)
	return _logger


## Godot's crash handler tells the tree, then prints the signal and backtrace. When the server cannot
## read this process's output, the crash is noted in `path` instead: the pid, then (Godot 4.5+) what
## is printed from here on.
static func note_crash(path: String) -> void:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_line("pid %d" % OS.get_process_id())
	f.close()
	var log: Object = logger()
	if log != null:
		log.set("crash_file", ProjectSettings.globalize_path(path))


static func release_logger() -> void:
	if _logger != null and OS.has_method("remove_logger"):
		OS.call("remove_logger", _logger)
	_logger = null


static func run(p: Dictionary, bindings: Dictionary, types: Dictionary) -> Variant:
	if p.has("file"):
		return await _run_file(str(p.file), bindings)
	var compiled: Dictionary = compile(str(p.get("code", "")), types, int(p.get("variant", -1)))
	if compiled.has("_error"):
		return compiled
	return await run_compiled(compiled, bindings)


## Profiling excludes compilation. The editor can select the variant its language server accepted.
static func compile(code: String, types: Dictionary, variant: int = -1) -> Dictionary:
	if code.strip_edges().is_empty():
		return {"_error": "The snippet is empty; pass GDScript statements in code."}
	var bodies: PackedStringArray = _bodies(code)
	if variant >= 0 and variant < bodies.size():
		bodies = PackedStringArray([bodies[variant]])
	var compiled: Dictionary = {}
	for body: String in bodies:
		compiled = _compile_snippet(body, types, logger())
		if not compiled.has("_error"):
			break
	return compiled


static func run_compiled(compiled: Dictionary, bindings: Dictionary) -> Variant:
	return await _execute(compiled, bindings, logger(), "The snippet failed at line %d: %s")


## Runs the `run()` function of a script file, compiled fresh from disk (no stale cached copy).
## Bindings are set on the instance where the script declares a variable of that name.
static func _run_file(path: String, bindings: Dictionary) -> Variant:
	var log: Object = logger()
	if not path.begins_with("res://") and not path.begins_with("user://"):
		path = "res://" + path.trim_prefix("/")
	if not FileAccess.file_exists(path):
		return {"_error": "Script %s does not exist." % path}
	var script: GDScript = GDScript.new()
	var source: String = FileAccess.get_file_as_string(path)
	var map: Array[int] = []
	# The editor only instantiates @tool scripts; a builder script usually is not one.
	if not source.begins_with("@tool"):
		source = "@tool\n" + source
		map.append(0)
	for i: int in source.count("\n") + 1:
		map.append(i + 1)
	script.source_code = source
	var own: String = as_file(script, path)
	var start: int = log.call("cursor") if log != null else 0
	var error: int = _reload(script)
	# A scene save can write and reload every edited script in the resource cache,
	# even while run() is executing. Only compilation needs the sibling path.
	if own != path:
		script.resource_path = _next_path("file") if error == OK else ""
	if error != OK:
		var entry: Dictionary = _compile_error(log, start, own)
		if entry.is_empty():
			return {"_error": "%s does not compile; check it with godot_validate." % path}
		var src_line: int = _source_line({"map": map}, int(entry.line))
		var reason: String = str(entry.text).trim_prefix("Parse Error: ")
		return {"_error": "%s:%d does not compile: %s" % [path, src_line, reason]}
	if own != path:
		own = script.resource_path
	if not script.can_instantiate():
		_forget_path(script)
		return {"_error": "%s cannot be instantiated; give it a class body with func run()." % path}
	if not script.get_script_method_list().any(func(m: Dictionary) -> bool: return m.name == "run"):
		_forget_path(script)
		return {
			"_error":
			(
				"%s has no run() function; add func run() (declare var editor, scene or tree to receive them)."
				% path
			),
		}
	return await _execute(
		{"script": script, "path": own, "file": path, "map": map}, bindings, log, path + ":%d: %s"
	)


## Before 4.6 there is no separate path cache. A unique sibling keeps relative
## preloads working without displacing the project's live script.
static func as_file(script: GDScript, path: String) -> String:
	if int(Engine.get_version_info().hex) < 0x040600:
		var sibling: String = path.get_base_dir().path_join(".mcp_" + _next_path("file").get_file())
		script.resource_path = sibling
		return sibling
	script.set_path_cache(path)
	return path


static func _execute(
	compiled: Dictionary, bindings: Dictionary, log: Object, failure: String
) -> Variant:
	var script: GDScript = compiled.script
	var instance: Object = script.new()
	var declared: Dictionary = {}
	for info: Dictionary in instance.get_property_list():
		declared[info.name] = true
	for key: String in bindings:
		if declared.has(key):
			instance.set(key, bindings[key])
	var start: int = log.call("cursor") if log != null else 0
	var value: Variant = await instance.call("run")
	if instance is Node:
		(instance as Node).queue_free()
	elif not instance is RefCounted:
		instance.free()
	var entries: Array = log.call("since", start) if log != null else []
	_forget_path(script)
	var result: Dictionary = {"value": Value.to_data(value)}
	if log == null:
		result.note = "Printed output capture needs Godot 4.5+."
		return result
	var output: String = ""
	var parse_error: String = ""
	for entry: Dictionary in entries:
		if entry.kind == "out" or entry.kind == "stderr":
			output += str(entry.text) + "\n"
		elif parse_error.is_empty() and str(entry.text).begins_with("Parse Error:"):
			parse_error = "%s:%d: %s" % [entry.file, entry.line, entry.text]
		elif entry.kind == "script" and str(entry.file) == compiled.path:
			if "Nonexistent function 'new'" in entry.text and not parse_error.is_empty():
				return {"_error": parse_error}
			return {"_error": failure % [_source_line(compiled, int(entry.line)), entry.text]}
	if not output.is_empty():
		result.output = output.left(MAX_OUTPUT)
	var errors: Array = _errors(entries, compiled)
	if not errors.is_empty():
		result.errors = errors.slice(0, 10)
		if errors.size() > 10:
			result.errors_omitted = errors.size() - 10
	return result


## Error and warning lines from log entries, with their script location and the line of the snippet
## that called it (mapped back through `compiled`). Entries with no script on the stack come from the
## engine's own work (rendering, the editor) and are left out.
static func _errors(entries: Array, compiled: Dictionary = {}) -> Array:
	var counts: Dictionary = {}
	for entry: Dictionary in entries:
		if entry.kind == "out" or entry.kind == "stderr":
			continue
		var text: String = str(entry.text)
		if NOISE.any(func(n: String) -> bool: return text.contains(n)):
			continue
		var frames: Array = entry.get("frames", [])
		if frames.is_empty():
			if not (
				str(entry.file).begins_with("res://")
				or (str(entry.file).is_empty() and entry.kind == "script")
			):
				continue
			frames = [[entry.file, entry.line]]
		var file: String = str(frames[0][0])
		if file.is_empty() or file.begins_with("gdscript://"):
			file = "<GDScript>"
		var at: String = "%s:%d" % [file, int(frames[0][1])]
		for i: int in frames.size():
			if str(frames[i][0]) != compiled.get("path"):
				continue
			var line: int = _source_line(compiled, int(frames[i][1]))
			var own: String = (
				"%s:%d" % [compiled.file, line]
				if compiled.has("file")
				else "snippet line %d" % line
			)
			at = own.trim_prefix("snippet ") if i == 0 else "%s, called from %s" % [at, own]
			break
		var message: String = ("WARNING: %s (%s)" if entry.kind == "warning" else "%s (%s)") % [text, at]
		counts[message] = int(counts.get(message, 0)) + 1
	var out: Array = []
	for message: String in counts:
		out.append(message if counts[message] == 1 else "%s (x%d)" % [message, counts[message]])
	return out


## A snippet's path puts it in the resource cache, and the editor's next scene save would then try
## to save it like any edited resource (and log that it cannot). A finished snippet needs no path.
static func _forget_path(script: GDScript) -> void:
	if is_snippet_file(script.resource_path):
		script.resource_path = ""


static func _next_path(kind: String) -> String:
	_counter += 1
	return "%s%s_%d_%d.gd" % [SNIPPET_DIR, kind, OS.get_process_id(), _counter]


static func sources(code: String, types: Dictionary) -> Array:
	var out: Array = []
	for body: String in _bodies(code):
		out.append(_build(body, types))
	return out


## Lines of `code` (from 0) that start inside a string: data, whose exact text must be kept.
static func _string_lines(code: String) -> Dictionary:
	var out: Dictionary = {}
	for found: RegExMatch in RegEx.create_from_string(COMMENT_OR_STRING).search_all(code):
		for i: int in found.get_string().count("\n"):
			out[code.left(found.get_start()).count("\n") + i + 1] = true
	return out


## The snippet as run() bodies to try: a one-line expression first as `return <it>`.
static func _bodies(code: String) -> PackedStringArray:
	var data: Dictionary = _string_lines(code)
	var given: PackedStringArray = code.split("\n")
	var lines: PackedStringArray = code.dedent().split("\n")
	for i: int in data:
		lines[i] = given[i]
	var body: String = "\n".join(lines).strip_edges(false, true)
	if body.count("\n") == data.size() and not body.strip_edges().begins_with("return"):
		return PackedStringArray(["return " + body.strip_edges(), body])
	return PackedStringArray([body])


static func _compile_snippet(body: String, types: Dictionary, log: Object) -> Dictionary:
	var built: Dictionary = _build(body, types)
	var script: GDScript = GDScript.new()
	script.source_code = built.source
	var path: String = _next_path("snippet")
	script.resource_path = path
	var compiled: Dictionary = {"script": script, "path": path, "map": built.map}
	var start: int = log.call("cursor") if log != null else 0
	if _reload(script) == OK:
		return compiled
	_forget_path(script)
	var entry: Dictionary = _compile_error(log, start, path)
	if entry.is_empty():
		return {
			"_error":
			"The snippet does not compile; check its syntax (error details need Godot 4.5+).",
		}
	var message: String = str(entry.text).trim_prefix("Parse Error: ")
	if message.contains("Standalone lambdas") or message.contains("not found in base self"):
		message += (
			" (declare helpers as top-level `func name():` blocks; they see the bindings, "
			+ "not the snippet's local variables)"
		)
	return {
		"_error":
		(
			"The snippet does not compile at line %d: %s"
			% [_source_line(compiled, int(entry.line)), message]
		),
	}


## Splits top-level `func` blocks off the snippet and builds the script source, mapping each
## generated line back to the snippet line it came from (0: generated).
static func _build(body: String, types: Dictionary) -> Dictionary:
	var header: String = "@tool\nextends RefCounted\n%s\n\n" % _warnings_ignored()
	for key: String in types:
		header += "var %s: %s\n" % [key, types[key]]
	header += "\n\nfunc run():\n"
	var lines: PackedStringArray = []
	var map: Array[int] = []
	for i: int in header.count("\n"):
		map.append(0)
	var main: Array = []
	var funcs: Array = []
	var in_func: bool = false
	var indent: String = "\t"
	var data: Dictionary = _string_lines(body)
	var snippet_lines: PackedStringArray = body.split("\n")
	for i: int in snippet_lines.size():
		var line: String = snippet_lines[i]
		var top: bool = (
			not data.has(i)
			and not line.is_empty()
			and not line.begins_with(" ")
			and not line.begins_with("\t")
			and not line.begins_with("#")
		)
		if line.begins_with(" ") and not data.has(i):
			indent = "    "
		if top:
			in_func = line.begins_with("func ") or line.begins_with("static func ")
		(funcs if in_func else main).append([i + 1, line])
	if main.all(
		func(item: Array) -> bool:
			return (
				str(item[1]).strip_edges().is_empty() or str(item[1]).strip_edges().begins_with("#")
			)
	):
		main.append([0, "pass"])
	for item: Array in main:
		lines.append(str(item[1]) if data.has(int(item[0]) - 1) else indent + str(item[1]))
		map.append(int(item[0]))
	if not funcs.is_empty():
		lines.append("")
		map.append(0)
		for item: Array in funcs:
			lines.append(str(item[1]))
			map.append(int(item[0]))
	return {"source": header + "\n".join(lines) + "\n", "map": map}


## Ignores every warning the project's settings know: a project (or Godot, as with
## inference_on_variant) may raise one to an error, and a throwaway snippet should still compile.
static func _warnings_ignored() -> String:
	if not _warnings_off.is_empty():
		return _warnings_off
	var names: PackedStringArray = []
	for info: Dictionary in ProjectSettings.get_property_list():
		var key: String = str(info.name)
		# Warning levels are ints; enable, exclude_addons and directory_rules are not warnings.
		if key.begins_with(WARNING_SETTINGS) and int(info.type) == TYPE_INT:
			names.append('"%s"' % key.trim_prefix(WARNING_SETTINGS))
	_warnings_off = "@warning_ignore_start(%s)" % ", ".join(names)
	return _warnings_off


## The first compile error logged for the script at `path` since `start`, or {}.
static func _compile_error(log: Object, start: int, path: String) -> Dictionary:
	if log != null:
		for entry: Dictionary in log.call("since", start):
			if (entry.kind == "script" or entry.kind == "error") and str(entry.file) == path:
				return entry
	return {}


## Line of the snippet (or file) for a line of the compiled script.
static func _source_line(compiled: Dictionary, line: int) -> int:
	var map: Array = compiled.get("map", [])
	if map.is_empty():
		return line
	if line >= 1 and line <= map.size() and int(map[line - 1]) > 0:
		return int(map[line - 1])
	return maxi(1, line - map.count(0))


## In a game under the editor's debugger, a parse error on the main thread stops the whole game
## at a debugger break; compiled on a worker thread the error is only reported.
static func _reload(script: GDScript) -> int:
	if not EngineDebugger.is_active():
		return script.reload()
	var thread: Thread = Thread.new()
	thread.start(script.reload)
	return int(thread.wait_to_finish())


func methods() -> Dictionary:
	return {"exec": exec}


func exec(p: Dictionary) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var bindings: Dictionary = {"tree": tree, "scene": tree.current_scene, "root": tree.root}
	var result: Variant = await run(p, bindings, GAME_TYPES)
	# One more frame, so an error the game raises right after (a script tripping over what the
	# snippet changed) is reported now, not by the next call.
	if typeof(result) == TYPE_DICTIONARY and not result.has("_error"):
		var log: Object = logger()
		var start: int = log.call("cursor") if log != null else 0
		await tree.process_frame
		if log != null:
			var later: Array = _errors(log.call("since", start))
			if not later.is_empty():
				result.errors_after = later.slice(0, 10)
				if later.size() > 10:
					result.errors_after_omitted = later.size() - 10
	return result
