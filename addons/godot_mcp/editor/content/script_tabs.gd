@tool
extends RefCounted
## Script.source_code can already contain unsaved typing. Compare disk with the text
## the tab last loaded or saved, even when the editor has since applied that typing.

const CONFLICT := (
	"%s changed on disk and in the script editor; ask the developer which to keep "
	+ "(to discard editor edits, use godot_editor script, then dialog with the "
	+ "reload button and discard: true)."
)

var _saved: Dictionary = {}


func setup(plugin: EditorPlugin) -> void:
	EditorInterface.get_script_editor().editor_script_changed.connect(_sync)
	plugin.resource_saved.connect(_sync, CONNECT_DEFERRED)
	_sync()


func teardown(plugin: EditorPlugin) -> void:
	EditorInterface.get_script_editor().editor_script_changed.disconnect(_sync)
	plugin.resource_saved.disconnect(_sync)
	for code: TextEdit in _tabs().values():
		if code.text_set.is_connected(_sync):
			code.text_set.disconnect(_sync)


func _tabs() -> Dictionary:
	var tabs: Dictionary = {}
	var editor: ScriptEditor = EditorInterface.get_script_editor()
	var scripts: Array[Script] = editor.get_open_scripts()
	var editors: Array[ScriptEditorBase] = editor.get_open_script_editors()
	for i: int in mini(scripts.size(), editors.size()):
		if scripts[i] == null or scripts[i].resource_path.is_empty():
			continue
		var code: TextEdit = editors[i].get_base_editor() as TextEdit
		if code != null:
			tabs[scripts[i].resource_path] = code
	return tabs


func _sync(resource: Resource = null) -> void:
	if resource != null and not resource is Script:
		return
	var current: Dictionary = {}
	for code: TextEdit in _tabs().values():
		# A reload replaces the text before Godot tags the new version as saved.
		if not code.text_set.is_connected(_sync):
			code.text_set.connect(_sync, CONNECT_DEFERRED)
		var id: int = code.get_instance_id()
		if code.get_version() == code.get_saved_version():
			current[id] = code.text.sha256_text()
		elif _saved.has(id):
			current[id] = _saved[id]
	_saved = current


func unsaved() -> Array:
	var tabs: Dictionary = _tabs()
	return tabs.keys().filter(
		func(path: String) -> bool:
			var code: TextEdit = tabs[path]
			return code.get_version() != code.get_saved_version()
	)


func conflicts() -> Array:
	var paths: Array = []
	var tabs: Dictionary = _tabs()
	for path: String in tabs:
		var code: TextEdit = tabs[path]
		if path.contains("::") or code.get_version() == code.get_saved_version():
			continue
		if not FileAccess.file_exists(path):
			paths.append(path)
			continue
		var disk: String = FileAccess.get_file_as_string(path).replace("\r\n", "\n")
		if disk != code.text and disk.sha256_text() != _saved.get(code.get_instance_id()):
			paths.append(path)
	return paths
