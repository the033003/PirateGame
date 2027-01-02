@tool
extends RefCounted
## File-level coordination with the server: which scenes are open/dirty, and picking up files
## the server changed on disk.

const McpScriptErrors := preload("res://addons/godot_mcp/editor/content/script_errors.gd")
const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")
const McpScriptTabs := preload("res://addons/godot_mcp/editor/content/script_tabs.gd")
const McpLoadedScripts := preload("res://addons/godot_mcp/editor/content/loaded_scripts.gd")

var ctx: McpContext
var _scripts: McpScriptTabs = McpScriptTabs.new()
var _loaded: McpLoadedScripts = McpLoadedScripts.new()
var _checked_scripts: Dictionary = {}
var _failed_scripts: Dictionary = {}
## Hash of the source each script last compiled with here: {path: hash}.
var _compiled: Dictionary = {}
## Hash of each open scene's file as the editor loaded or last saved it: {path: sha256}.
var _disk: Dictionary = {}
## Undo history of each scene tab shown since it was loaded: {path: history id}.
var _histories: Dictionary = {}
## Resource edits go into the global history and can make Play rewrite a clean tab.
var _global_version: int = 0
## The scene tabs, before Godot 4.7, which cannot list unsaved scenes otherwise.
var _tabs: TabBar
## Scenes the editor saved since the last check_save().
var _saved: Array = []


func setup() -> void:
	_scripts.setup(ctx.plugin)
	_loaded.setup(ctx.plugin, _scripts)
	ctx.server.outdated = _loaded.refusal
	ctx.server.request_started.connect(_reset_checks)
	_global_version = _global_history().get_version()
	if not EditorInterface.has_method("get_unsaved_scenes"):
		var base: Control = EditorInterface.get_base_control()
		var holder: Node = base.find_children("*", "EditorSceneTabs", true, false)[0]
		_tabs = holder.find_children("*", "TabBar", true, false)[0]
	_sync_tabs()
	ctx.plugin.scene_changed.connect(_sync_tabs)
	ctx.plugin.scene_saved.connect(_on_scene_saved)
	ctx.plugin.scene_closed.connect(_on_scene_closed)


func teardown() -> void:
	ctx.server.outdated = Callable()
	_loaded.teardown(ctx.plugin)
	_scripts.teardown(ctx.plugin)
	ctx.server.request_started.disconnect(_reset_checks)
	ctx.plugin.scene_changed.disconnect(_sync_tabs)
	ctx.plugin.scene_saved.disconnect(_on_scene_saved)
	ctx.plugin.scene_closed.disconnect(_on_scene_closed)


func methods() -> Dictionary:
	return {
		"editor.open_scenes": open_scenes,
		"files.changed": files_changed,
		"files.check_script": check_script,
		"files.check_save": check_save,
		"files.check_play": check_play,
		"files.may_save": may_save,
		"files.saved": saved,
		"files.save_failed": save_failed,
		"files.reload_scene": reload_scene,
		"files.refresh": refresh,
		"files.backed_up": backed_up,
		"files.settle": settle,
		"files.edited_by_others": edited_by_others,
		"files.stale_uids": stale_uids,
		"files.unsaved_scripts": unsaved_scripts,
		"files.changed_on_disk": changed_on_disk,
		"files.outdated": outdated,
		"files.check_script_write": check_script_write,
	}


## Loaded scripts whose files changed (content/loaded_scripts.gd).
func outdated(_p: Dictionary) -> Array:
	return _loaded.outdated()


## Refuses to change a loaded script while the editor holds unsaved work: the change needs a restart,
## and by then nothing can be saved any more.
func check_script_write(p: Dictionary) -> Dictionary:
	var before: Array = _loaded.outdated(p.paths)
	var loaded: Array = p.paths.filter(
		func(path: String) -> bool:
			return McpLoadedScripts.is_script(path) and ResourceLoader.has_cached(path)
	)
	if loaded.is_empty():
		return {}
	var unsaved: Array = _unsaved_scenes().keys().map(
		func(path: String) -> String: return "a new scene" if path.is_empty() else path
	)
	unsaved.append_array(_scripts.unsaved())
	unsaved.append_array(ctx.server.methods["resource.unsaved"].call({}))
	var action: String = ctx.server.methods["resource.unsaved_action"].call({})
	# No tool can save this one, and a restart refuses while it is there.
	if not action.is_empty():
		return ctx.err(
			(
				'Changing %s needs an editor restart, but the change "%s" is not saved; ask the'
				+ " developer to save it (saving any scene does) or undo it in the editor."
			)
			% [McpLoadedScripts.listed(loaded), action]
		)
	if unsaved.is_empty():
		return {}
	if not before.is_empty():
		return ctx.err(
			(
				"%s cannot be saved any more because the editor still runs the old version of %s;"
				+ ' godot_editor {action: "restart", discard: true} drops unsaved scenes and'
				+ " resources, so ask first if they are not yours."
			)
			% [McpLoadedScripts.listed(unsaved), McpLoadedScripts.listed(before)]
		)
	return ctx.err(
		(
			"Changing %s needs an editor restart, but %s is not saved; save it first with"
			+ ' godot_editor {action: "stop", save: true}, and ask the developer if it is not yours.'
		)
		% [McpLoadedScripts.listed(loaded), McpLoadedScripts.listed(unsaved)]
	)


## Which of these open scenes may hold edits the agent did not make; a save writes those too, so
## revert must ask before it discards them. A scene whose undo history is unknown counts as edited
## by someone else, and so does an unsaved one without undo actions (mark_scene_as_unsaved).
func edited_by_others(p: Dictionary) -> Variant:
	_sync_tabs()
	var unsaved: Dictionary = _unsaved_scenes()
	var out: Array = []
	for path: String in p.get("paths", []):
		var history: UndoRedo = _history_of(path)
		if history == null or (unsaved.has(path) and not history.has_undo()):
			out.append(path)
			continue
		for i: int in history.get_current_action() + 1:
			if not history.get_action_name(i).begins_with("MCP: "):
				out.append(path)
				break
	return out


## Waits until a running filesystem scan has applied what it found. It may write the .uid of a new
## script, which would bring back a .uid the server is about to delete, and until it ends the
## editor ignores update_file().
func settle(_p: Dictionary) -> Variant:
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	var tree: SceneTree = ctx.plugin.get_tree()
	var deadline: int = Time.get_ticks_msec() + 30000
	while fs.is_scanning() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	await tree.process_frame
	return {}


## Runs `method` with `params` once the server has backed up `paths`, which its edits may then
## save (ctx.check_saves).
func backed_up(p: Dictionary) -> Variant:
	var method: String = str(p.get("method", ""))
	if not ctx.server.methods.has(method):
		return ctx.err(
			(
				"The editor plugin has no method %s; update the addon with `godot-mcp install`."
				% method
			)
		)
	ctx.saves_backed_up = PackedStringArray(p.get("paths", []))
	var result: Variant = await ctx.server.methods[method].call(p.get("params", {}))
	ctx.saves_backed_up = PackedStringArray()
	return result


## [{path, dirty, current}] for every scene tab.
func open_scenes(_p: Dictionary) -> Variant:
	var out: Array = []
	var current: String = ctx.current_scene_path()
	var unsaved: Dictionary = _unsaved_scenes()
	for path: String in ctx.open_scene_paths():
		out.append({"path": path, "dirty": unsaved.has(path), "current": path == current})
	return out


## Makes the editor read files changed on disk and reloads open scenes that are not dirty. After a
## change to a loaded script it only registers the files, because the editor needs a restart.
func files_changed(p: Dictionary) -> Variant:
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	# During a scan update_file() skips every file and scan() does nothing, so a file written now
	# would stay unknown (no .uid) until some later scan.
	await settle({})
	var paths: Array = p.get("paths", [])
	await _follow_moves(paths)
	if not _loaded.outdated(paths).is_empty():
		return _only_register(p, paths)
	var open: PackedStringArray = ctx.open_scene_paths()
	var dirty: Dictionary = _unsaved_scenes()
	var reloaded: Array = []
	var conflicts: Array = []
	# A snippet may have saved an open scene through the editor itself; reloading that tab would
	# throw away its undo history. Open scenes changed behind the editor's back get its own prompt.
	var from_snippet: bool = bool(p.get("refresh_cache", false))
	# The server checks for changes made outside MCP before it writes; a snippet does not.
	var resources: Array = ctx.server.methods["resource.unsaved"].call(
		{"paths": paths if from_snippet else []}
	)
	var scripts: Array = _scripts.unsaved()
	for path: String in paths:
		if not path.begins_with("res://"):
			continue
		# The editor keeps a file's uid cached until the file itself is updated; scene saves write
		# that cached uid, not the one in a .uid sidecar written since.
		if path.ends_with(".uid"):
			if FileAccess.file_exists(path.trim_suffix(".uid")):
				fs.update_file(path.trim_suffix(".uid"))
			continue
		if FileAccess.file_exists(path):
			fs.update_file(path)
		if resources.has(path) or scripts.has(path):
			conflicts.append(path)
		elif from_snippet and open.has(path):
			if dirty.has(path):
				conflicts.append(path)
		elif open.has(path) and not dirty.has(path) and FileAccess.file_exists(path):
			# Reloading a scene whose file was deleted (a revert removing a scene it created) crashes 4.4.
			var loaded: Dictionary = await reload_scene({"path": path})
			if ctx.is_err(loaded):
				conflicts.append(path)
			else:
				reloaded.append(path)
		elif path.get_extension().to_lower() in ["gd", "gdshader"]:
			reload_from_disk(path)
		elif (
			(from_snippet or path.get_extension().to_lower() in ["tres", "res"])
			and ResourceLoader.has_cached(path)
			and FileAccess.file_exists(path)
		):
			# Written behind the cache's back (a snippet's ResourceSaver, a server write or reference
			# rewrite): later loads must see the file. update_file() above records the new
			# modification time, so the scan would not reload it.
			ctx.server.methods["resource.refresh"].call({"path": path})
	# project.godot lives in ProjectSettings; without this the editor would save the old values back.
	if paths.has("res://project.godot") and ctx.server.methods.has("project.reload"):
		var result: Variant = ctx.server.methods["project.reload"].call(p)
		if ctx.is_err(result):
			return result
	# After the settings: a move also changes the path of the bus layout in them.
	ctx.server.methods["audio.files_changed"].call({"paths": paths})
	fs.scan()
	return {"reloaded": reloaded, "conflicts": conflicts}


## While loaded scripts are outdated, loading a scene or resource would mix old and new scripts.
## The restart loads them; until then only the file list and the project settings follow.
func _only_register(p: Dictionary, paths: Array) -> Dictionary:
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	for path: String in paths:
		if path.begins_with("res://") and FileAccess.file_exists(path.trim_suffix(".uid")):
			fs.update_file(path.trim_suffix(".uid"))
	if paths.has("res://project.godot"):
		var result: Variant = ctx.server.methods["project.reload"].call(p)
		if ctx.is_err(result):
			return result
	fs.scan()
	return {"reloaded": [], "conflicts": [], "outdated": _loaded.outdated()}


## Points the uid of each moved file at its new path. update_file() can leave that to the scan in a
## new folder, too late for the reloads. A loaded script moves along, as in the FileSystem dock: a
## second copy at the new path would be another type, and resources that use it would not fit the
## properties of the scripts compiled before the move.
func _follow_moves(paths: Array) -> void:
	var script_moved: bool = false
	for path: String in paths:
		if (
			not path.get_extension().to_lower() in ["gd", "tscn", "scn", "tres", "res"]
			or not FileAccess.file_exists(path)
		):
			continue
		var uid: int = ResourceLoader.get_resource_uid(path)
		if not ResourceUID.has_id(uid):
			continue
		var old: String = ResourceUID.get_id_path(uid)
		if not old in paths or FileAccess.file_exists(old):
			continue
		ResourceUID.set_id(uid, path)
		if path.get_extension().to_lower() == "gd" and ResourceLoader.has_cached(old):
			load(old).take_over_path(path)
			script_moved = true
	if script_moved:
		# Scripts that name its class compile again only once the class list has the new path.
		EditorInterface.get_resource_filesystem().scan()
		await settle({})


## Brings every loaded shader in line with the disk and compiles loaded scripts again that did not
## compile before. `classes` ({name: path} from the files on disk) are registered and waited for when
## the editor's class list lacks them. Returns the paths reloaded, as `outdated` loaded scripts that
## need a restart, and as conflicts scripts edited both on disk and in the script editor.
func refresh(p: Dictionary) -> Variant:
	var fs: EditorFileSystem = EditorInterface.get_resource_filesystem()
	var wanted: Dictionary = p.get("classes", {})
	var missing: Array = _missing_classes(wanted)
	if not missing.is_empty():
		for name: String in missing:
			fs.update_file(str(wanted[name]))
		var tree: SceneTree = ctx.plugin.get_tree()
		var deadline: int = Time.get_ticks_msec() + 2000
		while not _missing_classes(wanted).is_empty() and Time.get_ticks_msec() < deadline:
			await tree.process_frame
		# update_file ignores files in folders the editor has not scanned yet; a scan finds them.
		if not _missing_classes(wanted).is_empty():
			fs.scan()
			deadline = Time.get_ticks_msec() + 15000
			await tree.process_frame
			while (
				(fs.is_scanning() or not _missing_classes(wanted).is_empty())
				and Time.get_ticks_msec() < deadline
			):
				await tree.process_frame
	var old: Array = _loaded.outdated()
	if not old.is_empty():
		return {
			"reloaded": [], "conflicts": _scripts.conflicts(), "failed": [], "outdated": old
		}
	var reloaded: Array = []
	var failed: Array[String] = []
	for path: String in Common.project_files():
		if not (path.get_extension().to_lower() in ["gd", "gdshader"]):
			continue
		match reload_from_disk(path):
			OK:
				fs.update_file(path)
				reloaded.append(path)
			FAILED:
				failed.append(path)
	# A base later in the traversal may now be ready.
	var cursor: int = McpScriptErrors.cursor()
	for path: String in failed.duplicate():
		if reload_from_disk(path) == OK:
			fs.update_file(path)
			reloaded.append(path)
			failed.erase(path)
	var out: Dictionary = {"reloaded": reloaded, "conflicts": _scripts.conflicts(), "failed": failed}
	if not failed.is_empty():
		out.script_errors = McpScriptErrors.first_errors(cursor, failed)
	return out


func changed_on_disk(_p: Dictionary) -> Array:
	_sync_tabs()
	var changed: Array = ctx.server.methods["resource.conflicts"].call({"disk_only": true})
	changed.append_array(_scripts.conflicts())
	for path: String in _disk:
		if FileAccess.file_exists(path) and _disk[path] != FileAccess.get_sha256(path):
			changed.append(path)
	return changed


## Paths of scripts with unsaved changes in the script editor; a server write to one would be
## overwritten when the developer saves it there.
func unsaved_scripts(_p: Dictionary) -> Variant:
	return _scripts.unsaved()


## Files whose .uid sidecar holds another uid than the editor has cached for them (a sidecar fixed
## by hand). The editor reads a sidecar again only when its file's modification time changes, so
## the server touches these before a rescan; until then scene saves write the cached uid.
func stale_uids(_p: Dictionary) -> Variant:
	var out: Array = []
	for path: String in Common.project_files():
		if not FileAccess.file_exists(path + ".uid"):
			continue
		var on_disk: int = ResourceLoader.get_resource_uid(path)
		if (
			on_disk != ResourceUID.INVALID_ID
			and on_disk != ResourceSaver.get_resource_id_for_path(path)
		):
			out.append(path)
	return out


func _reset_checks(_peer: int, _method: String) -> void:
	_checked_scripts.clear()


## Check bases first so the derived placeholder gets the new inherited exports.
func check_script(script: Script) -> Dictionary:
	if not script is GDScript:
		return {}
	var id: int = script.get_instance_id()
	if _checked_scripts.has(id):
		return _checked_scripts[id]
	_checked_scripts[id] = _check_exports(script)
	return _checked_scripts[id]


func _check_exports(script: GDScript) -> Dictionary:
	var path: String = script.resource_path
	if path.get_extension().to_lower() != "gd" or path.contains("::"):
		return check_script(script.get_base_script())
	if _scripts.unsaved().has(path):
		return ctx.err("Save the unsaved changes in %s before editing its properties." % path)
	if not FileAccess.file_exists(path):
		return ctx.err("Restore %s before editing its properties." % path)
	var base: Dictionary = check_script(script.get_base_script())
	if ctx.is_err(base):
		return base
	var result: Error = _recompile(script, base.get("changed", false) or not _compiles(script))
	if result == FAILED:
		return ctx.err(
			(
				"Fix the script errors in %s before editing its properties; if godot_validate finds"
				+ " none, run godot_editor restart."
			)
			% path
		)
	return {"changed": result == OK}


## A script can match its file without compiling: the developer saved a mistake, or the editor
## opened with one. Only a valid @tool script can say so; compile any other once to find out.
func _compiles(script: GDScript) -> bool:
	return (
		script.can_instantiate()
		or _compiled.get(script.resource_path) == script.source_code.hash()
	)


## Compiles a loaded script again whose text matches its file: one that failed before can work once
## what it uses exists. A changed text needs a restart instead (content/loaded_scripts.gd).
func _recompile(script: Script, force: bool = false) -> Error:
	var path: String = script.resource_path
	if not force and not _failed_scripts.has(path):
		return ERR_SKIP
	var error: Error = script.reload(true)
	if error == ERR_COMPILATION_FAILED:
		# After a move the first compile fails on the old path of what the script used before. Godot
		# has forgotten that path now.
		error = script.reload(true)
	if error == OK:
		_failed_scripts.erase(path)
		_compiled[path] = script.source_code.hash()
		return OK
	_failed_scripts[path] = true
	return FAILED


func reload_from_disk(path: String) -> Error:
	if (
		not ResourceLoader.has_cached(path)
		or not FileAccess.file_exists(path)
		or _scripts.unsaved().has(path)
	):
		return ERR_SKIP
	var res: Resource = ResourceLoader.load(path)
	if res is Script:
		return _recompile(res)
	if res is Shader:
		var text: String = FileAccess.get_file_as_string(path)
		if (res as Shader).code != text:
			(res as Shader).code = text
			return OK
	return ERR_SKIP


## Paths of open scenes with unsaved changes.
func _unsaved_scenes() -> Dictionary:
	var dirty: Dictionary = {}
	if EditorInterface.has_method("get_unsaved_scenes"):
		for path: String in EditorInterface.call("get_unsaved_scenes"):
			dirty[_real_scene_path(path)] = true
		return dirty
	# The editor marks their tabs. A title is the file's name, with its folder or extension only
	# when another tab has the same one.
	var open: PackedStringArray = ctx.open_scene_paths()
	for i: int in _tabs.tab_count:
		var title: String = _tabs.get_tab_title(i)
		if not title.ends_with("(*)"):
			continue
		var name: String = title.trim_suffix("(*)")
		# A root-relative title can also be the suffix of a longer path.
		var exact: String = "res://" + name
		var matches: Array[String] = []
		for path: String in open:
			if path == exact or path.get_basename() == exact:
				matches.assign([path])
				break
			if path.ends_with("/" + name) or path.get_basename().ends_with("/" + name):
				matches.append(path)
		for path: String in matches:
			dirty[path] = true
	return dirty


## The undo history of `path`, or null if its tab was not shown since it was loaded.
func _history_of(path: String) -> UndoRedo:
	if not _histories.has(path):
		return null
	return ctx.plugin.get_undo_redo().get_history_undo_redo(int(_histories[path]))


func _track(path: String) -> void:
	_disk[path] = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""


## Records the file of every tab not known yet and forgets closed tabs. The first scene_changed
## after startup lists all restored tabs, also those not shown yet. A new root in a known tab is no
## reload: Godot rebuilds a scene from memory once a sub-scene of it was saved.
func _sync_tabs(_root: Node = null) -> void:
	var open: PackedStringArray = ctx.open_scene_paths()
	for path: String in open:
		if not path.is_empty() and not _disk.has(path):
			_track(path)
	for path: String in _disk.keys():
		if not open.has(path):
			_forget(path)
	var root: Node = EditorInterface.get_edited_scene_root()
	if root != null and not root.scene_file_path.is_empty():
		_histories[root.scene_file_path] = ctx.plugin.get_undo_redo().get_object_history_id(root)


func reload_scene(p: Dictionary) -> Dictionary:
	var path: String = str(p.path)
	if (
		not FileAccess.file_exists(path)
		or not ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) is PackedScene
	):
		return ctx.err("Cannot load %s; fix the file before reloading." % path)
	if not await ctx.reload_tab(path):
		return ctx.err("The editor did not reload %s; reload it there before editing it." % path)
	_track(path)
	return {"reloaded": path}


## The open scenes that saving everything (save_all, play, quit) may write.
func may_save(p: Dictionary) -> Array:
	if p.get("play", false) and not EditorInterface.get_editor_settings().get_setting(
		"run/auto_save/save_before_running"
	):
		return []
	# Godot 4.4 rewrites every tab, edited or not.
	var paths: Dictionary = _unsaved_scenes()
	if Engine.get_version_info().hex < 0x040600:
		for path: String in ctx.open_scene_paths():
			paths[path] = true
	# Play also rewrites the active scene when a separate resource has unsaved edits.
	var current: String = ctx.current_scene_path()
	if p.get("play", false):
		if not current.is_empty():
			paths[current] = true
		for script: Script in EditorInterface.get_script_editor().get_open_scripts():
			if (
				script != null
				and script.resource_path.begins_with("res://")
				and script.resource_path.get_extension().to_lower() == "gd"
			):
				paths[script.resource_path] = true
	return paths.keys()


func _global_history() -> UndoRedo:
	return ctx.plugin.get_undo_redo().get_history_undo_redo(EditorUndoRedoManager.GLOBAL_HISTORY)


## On 4.6+ a clean active tab can follow the disk unless resource edits may force a save.
func check_play(p: Dictionary) -> Dictionary:
	var conflict: Dictionary = check_save(p)
	if not ctx.is_err(conflict) or Engine.get_version_info().hex < 0x040600:
		return conflict
	var current: String = ctx.current_scene_path()
	if (
		not conflict.has("path")
		or conflict.path != current
		or _unsaved_scenes().has(current)
		or _global_history().get_version() != _global_version
	):
		return conflict
	var result: Dictionary = await reload_scene({"path": current})
	if ctx.is_err(result):
		return result
	return check_save(p)


## Refuses a save that would overwrite a file changed since the editor loaded or saved it.
func check_save(p: Dictionary) -> Dictionary:
	_saved.clear()
	# Saving a scene also saves unrelated script tabs, including on Save As and Play.
	var scripts: Array = _scripts.conflicts()
	if not scripts.is_empty():
		return ctx.err(
			McpScriptTabs.CONFLICT % scripts[0]
		)
	var conflict: Dictionary = ctx.server.methods["resource.check_save"].call({})
	if ctx.is_err(conflict):
		return conflict
	var paths: Array = p.get("paths", Array(ctx.open_scene_paths()))
	for path: String in paths:
		if not _disk.has(path) or bool(p.get("overwrite", false)):
			continue
		if not FileAccess.file_exists(path) or _disk[path] != FileAccess.get_sha256(path):
			var message: String = (
				"%s changed on disk since the editor loaded it; use godot_editor open with"
				+ " reload: true or save that scene with overwrite: true."
			)
			return {"_error": message % path, "path": path}
	return {}


## The scenes saved since the last check_save(). A lambda in methods() would keep this module, and
## through it the whole plugin, from being freed.
func saved(p: Dictionary) -> Variant:
	if p.get("hashes", false):
		var hashes: Dictionary = {}
		for path: String in _saved:
			hashes[path] = _disk.get(path, "")
		return hashes
	return _saved.duplicate()


## A failed write can still leave the tab marked clean. Keep those edits open for a retry.
func save_failed(p: Dictionary) -> Dictionary:
	if p.get("play", false) and EditorInterface.is_playing_scene():
		EditorInterface.stop_playing_scene()
	var current: String = ctx.current_scene_path()
	var open: PackedStringArray = ctx.open_scene_paths()
	var tree: SceneTree = ctx.plugin.get_tree()
	for path: String in p.paths:
		if not open.has(path):
			continue
		if ctx.current_scene_path() != path:
			EditorInterface.open_scene_from_path(path)
			# Before 4.7 Godot ignores a second tab switch in the same frame.
			await tree.process_frame
		if ctx.current_scene_path() == path:
			EditorInterface.mark_scene_as_unsaved()
	if current != ctx.current_scene_path() and open.has(current):
		EditorInterface.open_scene_from_path(current)
		await tree.process_frame
	# Older editors refresh the tab titles on a later frame.
	for i: int in 30:
		var dirty: Dictionary = _unsaved_scenes()
		if p.paths.all(func(path: String) -> bool: return dirty.has(path)):
			if current != ctx.current_scene_path():
				return ctx.err("Saving failed; switch back to %s before editing." % current)
			return {}
		await tree.process_frame
	return ctx.err(
		"Saving failed for %s; keep the editor open and retry before closing any tabs."
		% ", ".join(PackedStringArray(p.paths))
	)


func _on_scene_saved(path: String) -> void:
	_global_version = _global_history().get_version()
	_track(path)
	if not _saved.has(path):
		_saved.append(path)
	# A save as emits this before the tab takes its new path.
	_sync_tabs.call_deferred()


## Godot reloads a tab by closing and opening it; for one in the background 4.7 emits only this.
func _on_scene_closed(path: String) -> void:
	_forget(path)
	_sync_tabs.call_deferred()


func _forget(path: String) -> void:
	_disk.erase(path)
	_histories.erase(path)


## Names in `wanted` ({name: path}) that the editor's global class list lacks or maps elsewhere.
func _missing_classes(wanted: Dictionary) -> Array:
	var known: Dictionary = {}
	for info: Dictionary in ProjectSettings.get_global_class_list():
		known[str(info["class"])] = str(info.path)
	return wanted.keys().filter(
		func(name: String) -> bool: return known.get(name, "") != str(wanted[name])
	)


## The real path for a path an engine list of open scenes gives (see ctx.open_scene_paths).
func _real_scene_path(listed: String) -> String:
	var engine: PackedStringArray = EditorInterface.get_open_scenes()
	var real: PackedStringArray = ctx.open_scene_paths()
	var at: int = engine.find(listed)
	if at < 0 or engine.count(listed) > 1 or engine.size() != real.size():
		return listed
	return real[at]
