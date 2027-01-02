@tool
extends RefCounted
## Unsaved changes to separate resources that were not made through MCP. Godot does not tell which
## files they touch, and its history can return to the saved version with other content in it (undo,
## then a different edit), so this follows the global undo history as it changes.

const UNKNOWN := -2

## The last outside action done, undone or redone since the last scene save, or "". A scene save
## also writes every edited resource; saving only the resource leaves Godot's prompt on quit.
var action: String = ""
var _history: UndoRedo
var _index: int = -1
## Index of the action that was current at the last scene save, or UNKNOWN once going back to that
## index may not bring back what was saved.
var _saved: int = -1
## A resource file was written on its own since then, so undoing to _saved no longer matches the disk.
var _written: bool = false


func setup(plugin: EditorPlugin) -> void:
	_history = plugin.get_undo_redo().get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY)
	# Enabled in the middle of a session, it cannot know which earlier actions were saved.
	for i: int in _history.get_history_count():
		_saved = UNKNOWN
		_note(i)
	_index = _history.get_current_action()
	_history.version_changed.connect(_on_version_changed)
	plugin.scene_saved.connect(_on_scene_saved)


func teardown(plugin: EditorPlugin) -> void:
	_history.version_changed.disconnect(_on_version_changed)
	plugin.scene_saved.disconnect(_on_scene_saved)


func file_written() -> void:
	if _index != _saved:
		_written = true


## Whether every action since the last scene save is an MCP one. Reads the history itself, so that
## Godot's save prompt still appears for a change that `action` missed.
func only_mcp_since_save() -> bool:
	var first: int = _saved + 1 if _saved != UNKNOWN and _index >= _saved else 0
	for i: int in range(first, _history.get_history_count()):
		if not _history.get_action_name(i).begins_with("MCP: "):
			return false
	return true


func _note(index: int) -> void:
	var name: String = _history.get_action_name(index)
	if not name.begins_with("MCP: "):
		action = name if not name.is_empty() else "unnamed action"


func _on_version_changed() -> void:
	var count: int = _history.get_history_count()
	var index: int = _history.get_current_action()
	var undone: bool = index < _index and _index < count
	if count > 0:
		_note(_index if undone else index)
	# Below the saved position a new action replaces the saved one, and a redo looks the same here.
	# An index that did not grow means a merge, whose undo may stop at a value in between, or a
	# cleared history.
	if not undone and index <= maxi(_saved, _index):
		_saved = UNKNOWN
	_index = index
	if index == _saved and not _written:
		action = ""


func _on_scene_saved(_path: String) -> void:
	_index = _history.get_current_action()
	_saved = _index
	_written = false
	action = ""
