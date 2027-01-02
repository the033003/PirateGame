extends SceneTree
## godot_exec {target: "headless"}: one fresh headless Godot of the project runs a snippet (or a
## script file's run()) with real instances of every script, @tool or not, and its autoloads.
## godot --headless --path <project> -s res://addons/godot_mcp/core/headless_exec.gd -- <args>
## The parameters file comes from GODOT_MCP_EXEC, so the user arguments are exactly the agent's.

const McpSnippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")

const TYPES := {"tree": "SceneTree", "root": "Window", "args": "PackedStringArray"}

var _saver: UidSaver = UidSaver.new()
var _id: String = ""


## Only wrap ResourceSaver writes in this process. A file changed during the run could equally
## have been saved by the developer, and the snippet can quit before returning a result.
class UidSaver extends ResourceFormatSaver:
	const McpCommon := preload("res://addons/godot_mcp/editor/content/common.gd")

	var restored: Dictionary = {}
	var lost: Dictionary = {}
	var _saving: bool = false

	func _recognize(_resource: Resource) -> bool:
		return not _saving and OS.get_thread_caller_id() == OS.get_main_thread_id()

	func _recognize_path(_resource: Resource, path: String) -> bool:
		return ProjectSettings.localize_path(path).begins_with("res://")

	func _save(resource: Resource, path: String, flags: int) -> Error:
		path = ProjectSettings.localize_path(path)
		# Scripts and imported files keep their uid in a file of its own, which no save touches.
		var has_sidecar: bool = [".uid", ".import"].any(
			func(extension: String) -> bool: return FileAccess.file_exists(path + extension)
		)
		var uid: int = ResourceUID.INVALID_ID if has_sidecar else McpCommon.file_uid(path)
		# Let Godot's normal saver handle the format and flags.
		_saving = true
		var err: Error = ResourceSaver.save(resource, path, flags)
		_saving = false
		if err != OK:
			return err
		err = McpCommon.restore_uids(path, uid)
		if uid == ResourceUID.INVALID_ID:
			return err
		if err == OK:
			restored[path] = true
		else:
			restored.erase(path)
			lost[path] = ResourceUID.id_to_text(uid)
		return OK


func _initialize() -> void:
	# Capture errors logged from here on, so the snippet's own are told apart (Godot 4.5+).
	McpSnippet.logger()
	ResourceSaver.add_resource_format_saver(_saver, true)
	_main()


func _finalize() -> void:
	ResourceSaver.remove_resource_format_saver(_saver)
	# tree.quit() ends a snippet before it returns a value, but its saves still count.
	if not _id.is_empty():
		_print_result({})


func _print_result(result: Dictionary) -> void:
	if not _saver.restored.is_empty():
		result.uids_restored = _saver.restored.keys()
	if not _saver.lost.is_empty():
		result.uids_lost = _saver.lost
	print("@@MCP-RESULT " + _id + " " + JSON.stringify(result))
	_id = ""


func _main() -> void:
	# Autoloads enter the tree before the first frame; snippets expect them there.
	await process_frame
	var text: String = FileAccess.get_file_as_string(OS.get_environment("GODOT_MCP_EXEC"))
	var p: Variant = JSON.parse_string(text) if not text.is_empty() else null
	var result: Variant = {"_error": "GODOT_MCP_EXEC does not name a parameters file."}
	if typeof(p) == TYPE_DICTIONARY:
		_id = str(p.get("id", ""))
		var bindings: Dictionary = {"tree": self, "root": root, "args": OS.get_cmdline_user_args()}
		result = await McpSnippet.run(p, bindings, TYPES)
	# Let a snippet's quit(n) take effect before setting our exit code.
	await process_frame
	var failed: bool = typeof(result) == TYPE_DICTIONARY and (result as Dictionary).has("_error")
	_print_result(result)
	quit(1 if failed else 0)
