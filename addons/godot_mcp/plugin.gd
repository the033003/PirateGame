@tool
extends EditorPlugin
## Godot MCP editor plugin: a localhost WebSocket endpoint for agents, the agent indicator,
## and the debugger channel to games started from the editor.

const McpServer := preload("res://addons/godot_mcp/core/server.gd")
const McpSession := preload("res://addons/godot_mcp/core/session.gd")
const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const McpDebugger := preload("res://addons/godot_mcp/core/debugger.gd")
const Snippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")

const AUTOLOAD_NAME := "McpRuntime"
const AUTOLOAD_PATH := "res://addons/godot_mcp/runtime/runtime.gd"
const HANDLER_DIR := "res://addons/godot_mcp/editor"
const INFO_DIR := "res://.godot/mcp"
const CRASH_FILE := "res://.godot/mcp/editor-crash.log"

var server: McpServer
var session: McpSession
var ctx: McpContext
var debugger: McpDebugger
var _modules: Array = []


func _enter_tree() -> void:
	# A headless editor the server runs only for its language server must not take over
	# .godot/mcp/editor.json from the developer's editor.
	if OS.get_environment("GODOT_MCP_WORKER") == "1":
		return
	server = McpServer.new()
	var err: Error = server.start()
	if err != OK:
		push_error("Godot MCP: could not listen on 127.0.0.1 (%s)." % error_string(err))
		return
	debugger = McpDebugger.new()
	add_debugger_plugin(debugger)
	session = McpSession.new()
	session.setup(self, server)
	ctx = McpContext.new()
	ctx.plugin = self
	ctx.server = server
	ctx.session = session
	ctx.debugger = debugger
	server.methods["batch"] = func(p: Dictionary) -> Variant:
		return await ctx.run_batch(p.get("ops", []), str(p.get("name", "batch")))
	server.methods["game.call"] = func(p: Dictionary) -> Variant:
		return await debugger.call_game(
			int(p.get("session", -1)),
			str(p.get("method", "")),
			p.get("params", {}),
			int(p.get("timeout_ms", 60000))
		)
	server.methods["session.state"] = session.state
	_load_modules()
	_announce_when_ready()


func _process(_delta: float) -> void:
	if server != null:
		server.poll()


func _enable_plugin() -> void:
	if not ProjectSettings.has_setting("autoload/" + AUTOLOAD_NAME):
		add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)


func _disable_plugin() -> void:
	if ProjectSettings.has_setting("autoload/" + AUTOLOAD_NAME):
		remove_autoload_singleton(AUTOLOAD_NAME)


func _exit_tree() -> void:
	if server == null:
		return
	_remove_info()
	server.stop()
	if session != null:
		session.teardown(self)
	if debugger != null:
		remove_debugger_plugin(debugger)
	for module: RefCounted in _modules:
		if module.has_method("teardown"):
			module.teardown()
	_modules.clear()
	server = null


## The server finds the note through editor.json "log".
func _notification(what: int) -> void:
	if what == NOTIFICATION_CRASH and server != null:
		Snippet.note_crash(CRASH_FILE)


## Every editor/*.gd module is a RefCounted with `var ctx` and `func methods() -> Dictionary`
## mapping wire method names ("node.set") to Callables.
func _load_modules() -> void:
	for file: String in DirAccess.get_files_at(HANDLER_DIR):
		if not file.ends_with(".gd"):
			continue
		var script: Script = load(HANDLER_DIR.path_join(file))
		if script == null or not script.can_instantiate():
			push_error("Godot MCP: %s failed to load." % file)
			continue
		var module: Object = script.new()
		module.set("ctx", ctx)
		if module.has_method("setup"):
			module.setup()
		server.methods.merge(module.methods(), true)
		_modules.append(module)


## Agents find the editor through editor.json, so write it only once the editor has finished
## loading: the first filesystem scan is done and the last session's scenes are reopened.
## Otherwise an agent's first edit could land in a scene the editor is about to switch away from.
func _announce_when_ready() -> void:
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	var tree: SceneTree = get_tree()
	while fs.is_scanning():
		await tree.process_frame
	for i: int in 10:
		await tree.process_frame
	if server != null:
		# Notes the texts the loaded scripts have now, before anything can change them.
		server.outdated.call()
		_write_info()


func _write_info() -> void:
	DirAccess.make_dir_recursive_absolute(INFO_DIR)
	var info: Dictionary = {
		"port": server.port,
		"token": server.token,
		"pid": OS.get_process_id(),
		"godot_version":
		(
			"%d.%d.%d"
			% [
				Engine.get_version_info().major,
				Engine.get_version_info().minor,
				Engine.get_version_info().patch,
			]
		),
		"project": ProjectSettings.globalize_path("res://"),
		"addon_version": get_plugin_version(),
		"headless": DisplayServer.get_name() == "headless",
		"log": ProjectSettings.globalize_path(CRASH_FILE),
	}
	DirAccess.remove_absolute(ProjectSettings.globalize_path(CRASH_FILE))
	var path: String = INFO_DIR.path_join("editor.json")
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("Godot MCP: cannot write %s." % path)
		return
	f.store_string(JSON.stringify(info))
	f.close()
	# The token is the only thing standing between other local users and the editor.
	FileAccess.set_unix_permissions(path, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_WRITE_OWNER)


func _remove_info() -> void:
	var path: String = INFO_DIR.path_join("editor.json")
	if not FileAccess.file_exists(path):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) == TYPE_DICTIONARY and int(data.get("pid", 0)) == OS.get_process_id():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
