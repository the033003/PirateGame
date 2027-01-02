@tool
extends RefCounted
## Project settings, input actions, autoloads and plugins changed through the running editor, so
## its in-memory ProjectSettings stay the truth and it never writes stale values back.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

const PROJECT := "res://project.godot"

var ctx: McpContext
# project.godot as the editor last read or saved it here.
var _disk: String = ""


func setup() -> void:
	_disk = FileAccess.get_sha256(PROJECT)


func methods() -> Dictionary:
	return {
		"project.get": get_setting,
		"project.set": set_settings,
		"project.autoload": autoload,
		"project.plugin": plugin_enabled,
		"project.reload": reload,
	}


func get_setting(p: Dictionary) -> Variant:
	var key: String = str(p.get("key", ""))
	if not ProjectSettings.has_setting(key):
		return {"key": key, "value": null, "set": false}
	var value: Variant = ProjectSettings.get_setting(key)
	var out: Dictionary = {"key": key, "value": ctx.out(value)}
	if (
		ProjectSettings.property_can_revert(key)
		and value == ProjectSettings.property_get_revert(key)
	):
		out["default"] = true
	return out


## settings: [{key, value}] with value as GDScript literal text, or null to erase.
func set_settings(p: Dictionary) -> Variant:
	_take_outside_edits()
	var changes: Array = p.get("settings", [])
	var parsed: Array = []
	for item: Dictionary in changes:
		var key: String = str(item.get("key", ""))
		var raw: Variant = item.get("value")
		var value: Variant = null
		if raw != null:
			value = str_to_var(str(raw))
			if value == null and str(raw).strip_edges() != "null":
				return ctx.err("Cannot parse %s for %s; pass a GDScript literal." % [raw, key])
		var old: Variant = (
			ProjectSettings.get_setting(key) if ProjectSettings.has_setting(key) else null
		)
		parsed.append([key, value, old])
	var ur: EditorUndoRedoManager = ctx.begin(str(p.get("what", "project settings")))
	# One call per direction: batch undo runs ops in reverse, and the save must follow the restore.
	ur.add_do_method(self, "_apply", parsed.map(func(c: Array) -> Array: return [c[0], c[1]]))
	ur.add_undo_method(self, "_apply", parsed.map(func(c: Array) -> Array: return [c[0], c[2]]))
	ctx.commit(PROJECT)
	return {"changed": parsed.map(func(c: Array) -> String: return c[0])}


func autoload(p: Dictionary) -> Variant:
	_take_outside_edits()
	var name: String = str(p.get("name", ""))
	var key: String = "autoload/" + name
	var path: String = str(p.get("path", ""))
	var old: Variant = (
		ProjectSettings.get_setting(key) if ProjectSettings.has_setting(key) else null
	)
	var ur: EditorUndoRedoManager = ctx.begin("autoload " + name)
	if bool(p.get("remove", false)):
		ur.add_do_method(self, "_autoload", name, "", false)
		ur.add_undo_method(self, "_apply", [[key, old]])
	elif bool(p.get("singleton", true)):
		ur.add_do_method(self, "_autoload", name, path, true)
		if old == null:
			ur.add_undo_method(self, "_autoload", name, "", false)
		else:
			ur.add_undo_method(self, "_apply", [[key, old]])
	else:
		ur.add_do_method(self, "_apply", [[key, path]])
		ur.add_undo_method(self, "_apply", [[key, old]])
	ctx.commit(PROJECT)
	return {"changed": [key]}


func plugin_enabled(p: Dictionary) -> Variant:
	_take_outside_edits()
	var path: String = str(p.get("path", ""))
	var enabled: bool = bool(p.get("enabled", true))
	var ur: EditorUndoRedoManager = ctx.begin(("enable " if enabled else "disable ") + path.get_base_dir().get_file())
	ur.add_do_method(self, "_plugin", path, enabled)
	ur.add_undo_method(self, "_plugin", path, not enabled)
	ctx.commit(PROJECT)
	if EditorInterface.is_plugin_enabled(path) != enabled:
		return ctx.err(
			(
				"Godot did not %s %s; check the Output panel for plugin errors."
				% ["enable" if enabled else "disable", path]
			)
		)
	return {"changed": ["editor_plugins/enabled"]}


## Applies project.godot from disk to the in-memory ProjectSettings (after a revert), so the editor
## does not save the old values back over the restored file.
func reload(p: Dictionary) -> Variant:
	var cfg: ConfigFile = ConfigFile.new()
	if cfg.load(PROJECT) != OK:
		return ctx.err("Cannot read project.godot.")
	var in_file: Dictionary = {}
	var changed: Array = []
	for section: String in cfg.get_sections():
		for key: String in cfg.get_section_keys(section):
			var full: String = key if section.is_empty() else section + "/" + key
			# Godot writes this line itself; as a setting it would be saved a second time.
			if full == "config_version":
				continue
			in_file[full] = true
			var value: Variant = cfg.get_value(section, key)
			if full == "editor_plugins/enabled":
				_sync_plugins(value)
			if not ProjectSettings.has_setting(full) or ProjectSettings.get_setting(full) != value:
				ProjectSettings.set_setting(full, value)
				changed.append(full)
	for prop: Dictionary in ProjectSettings.get_property_list():
		var name: String = prop.name
		if in_file.has(name) or not (int(prop.usage) & PROPERTY_USAGE_STORAGE):
			continue
		if not (
			name.begins_with("input/")
			or name.begins_with("autoload/")
			or name.begins_with("editor_plugins/")
		):
			if (
				not ProjectSettings.property_can_revert(name)
				or ProjectSettings.get_setting(name) == ProjectSettings.property_get_revert(name)
			):
				continue
		if name.begins_with("input/ui_") and ProjectSettings.property_can_revert(name):
			continue
		if name == "editor_plugins/enabled":
			_sync_plugins(PackedStringArray())
		var reverted: Variant = (
			ProjectSettings.property_get_revert(name)
			if ProjectSettings.property_can_revert(name)
			else null
		)
		ProjectSettings.set_setting(name, reverted)
		changed.append(name)
	if p.get("save_project", false) and ProjectSettings.save() != OK:
		return ctx.err("Could not save project.godot; check its permissions.")
	_disk = FileAccess.get_sha256(PROJECT)
	return {"changed": changed}


## The editor saves its own copy of every setting, so one added to the file since (by hand, by Git)
## would be lost: take the file's settings first. Undo and redo save too, hence also in the steps.
func _take_outside_edits() -> void:
	if FileAccess.get_sha256(PROJECT) != _disk:
		reload({})


func _save() -> void:
	ProjectSettings.save()
	_disk = FileAccess.get_sha256(PROJECT)


## Sets [[key, value], …] (null erases) and saves project.godot.
func _apply(pairs: Array) -> void:
	_take_outside_edits()
	for pair: Array in pairs:
		ProjectSettings.set_setting(pair[0], pair[1])
	_save()


func _autoload(name: String, path: String, add: bool) -> void:
	_take_outside_edits()
	if add:
		ctx.plugin.add_autoload_singleton(name, path)
	else:
		ctx.plugin.remove_autoload_singleton(name)
	_save()


func _plugin(path: String, enabled: bool) -> void:
	_take_outside_edits()
	EditorInterface.set_plugin_enabled(path, enabled)
	_save()


func _sync_plugins(wanted: Variant) -> void:
	var want: PackedStringArray = wanted if wanted is PackedStringArray else PackedStringArray()
	var have: PackedStringArray = ProjectSettings.get_setting(
		"editor_plugins/enabled", PackedStringArray()
	)
	for path: String in have:
		if not want.has(path) and not path.contains("/godot_mcp/"):
			EditorInterface.set_plugin_enabled(path, false)
	for path: String in want:
		if not have.has(path):
			EditorInterface.set_plugin_enabled(path, true)
