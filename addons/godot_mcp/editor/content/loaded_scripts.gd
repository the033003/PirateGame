@tool
extends RefCounted
## Loaded scripts whose files changed. Godot can take a new text into a loaded script, but scripts
## that extend it and objects that use it keep the old layout of variables: values end up in other
## variables, saves write null, and callbacks crash. Only an editor restart loads the new version
## safely, so until then the server refuses every call that could load or save project files.

const McpScriptTabs := preload("res://addons/godot_mcp/editor/content/script_tabs.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")
## This add-on's own scripts: an update asks for a restart itself.
const OWN := "res://addons/godot_mcp/"
## Read anew for every call, and no object outlives the call (editor/ext.gd).
const COMMANDS := "res://mcp/commands.gd"

var _tabs: McpScriptTabs
## Stays until the restart, also when the old text comes back: a value may be wrong already.
var _outdated: Dictionary = {}
## Text each loaded script had when first seen: {path: [instance id, hash]}. Godot reloads scripts
## open in its script editor by itself, for example when its window gets focus. The text then equals
## the file, and only this shows that it changed.
var _seen: Dictionary = {}


func setup(plugin: EditorPlugin, tabs: McpScriptTabs) -> void:
	_tabs = tabs
	plugin.resource_saved.connect(_on_saved)


func teardown(plugin: EditorPlugin) -> void:
	plugin.resource_saved.disconnect(_on_saved)


static func is_script(path: String) -> bool:
	return (
		path.get_extension().to_lower() == "gd"
		and not path.contains("::")
		and not path.begins_with(OWN)
		and path != COMMANDS
	)


## Explicitly loaded scripts under .gdignore are absent from the editor index. Check write
## targets as well, so their pre-write text is remembered even if Godot reloads them itself.
func outdated(targets: Array = []) -> Array:
	var typing: Array = _tabs.unsaved()
	for path: String in _tabs.conflicts():
		_outdated[path] = true
	var paths: Dictionary = {}
	# A deleted file leaves the file list, but its script can still be loaded.
	for path: String in Common.project_files() + _seen.keys() + targets:
		if is_script(path):
			paths[path] = true
	for path: String in paths:
		if not ResourceLoader.has_cached(path):
			_seen.erase(path)
		elif not _outdated.has(path) and not typing.has(path) and _changed(path):
			_outdated[path] = true
	return _outdated.keys()


func _changed(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return true
	var script: Script = load(path) as Script
	if script == null:
		return false
	var text: String = script.source_code.replace("\r\n", "\n")
	if text != FileAccess.get_file_as_string(path).replace("\r\n", "\n"):
		return true
	var now: Array = [script.get_instance_id(), text.hash()]
	var before: Array = _seen.get(path, now)
	_seen[path] = now
	return before[0] == now[0] and before[1] != now[1]


## The developer saved this script in the script editor, which is Godot's own way to change a loaded
## script. That is not the server's to refuse.
func _on_saved(resource: Resource) -> void:
	if resource is Script:
		_seen.erase(resource.resource_path)


## Why the editor cannot take a call now, or "".
func refusal() -> String:
	var paths: Array = outdated()
	if paths.is_empty():
		return ""
	var conflicts: Array = _tabs.conflicts()
	if not conflicts.is_empty():
		return McpScriptTabs.CONFLICT % conflicts[0]
	return (
		(
			"The editor still runs the old version of %s; finish your script changes, then run"
			+ ' godot_editor {action: "restart"}.'
		)
		% listed(paths)
	)


static func listed(paths: Array) -> String:
	var shown: String = ", ".join(PackedStringArray(paths.slice(0, 5)))
	return shown if paths.size() <= 5 else "%s and %d more" % [shown, paths.size() - 5]
