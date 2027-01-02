@tool
extends RefCounted
## Resources: read, create, edit (undoable), save, duplicate, diff.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")
const McpResourceDiff := preload("res://addons/godot_mcp/editor/content/resource_diff.gd")
const McpOutsideEdits := preload("res://addons/godot_mcp/editor/content/outside_edits.gd")

var ctx: McpContext
var _outside: McpOutsideEdits = McpOutsideEdits.new()
# Each file has its own saved position, even when several share one undo action.
var _edits: Dictionary = {}
var _next_edit: int = 0
# A reload between editor.cached_files and resource.matching_files can make another
# writer's file match the cache. Track these paths separately for each saving client.
var _before_reload: Dictionary = {}
var _peer: int = 0


func setup() -> void:
	_outside.setup(ctx.plugin)
	ctx.server.request_started.connect(_begin_request)
	ctx.server.agent_disconnected.connect(_forget)
	ctx.plugin.resource_saved.connect(_on_saved)
	EditorInterface.get_resource_filesystem().resources_reload.connect(_on_reload)
	ctx.plugin.scene_saved.connect(_after_scene_save, CONNECT_DEFERRED)


func teardown() -> void:
	_outside.teardown(ctx.plugin)
	ctx.server.request_started.disconnect(_begin_request)
	ctx.server.agent_disconnected.disconnect(_forget)
	ctx.plugin.resource_saved.disconnect(_on_saved)
	EditorInterface.get_resource_filesystem().resources_reload.disconnect(_on_reload)
	ctx.plugin.scene_saved.disconnect(_after_scene_save)


## ResourceSaver leaves Godot's global undo history marked dirty even after a verified save.
## Only retire it on quit if MCP made every change since the last scene save, once each is saved or
## explicitly discarded.
func prepare_quit(_p: Dictionary) -> void:
	if _outside.only_mcp_since_save():
		ctx.plugin.get_undo_redo().clear_history(EditorUndoRedoManager.GLOBAL_HISTORY, false)


func track_edit(p: Dictionary) -> void:
	var path: String = str(p.path)
	if not _edits.has(path):
		# A stale cached copy can predate our first edit. A later scene save can flush it.
		_edits[path] = {"current": 0, "saved": 0, "disk": _matching_hash(path, load(path))}
	var ur: EditorUndoRedoManager = ctx.plugin.get_undo_redo()
	_next_edit += 1
	var saves: bool = p.get("saves", false)
	ur.add_do_method(self, "_set_edit", path, _next_edit, saves)
	ur.add_undo_method(self, "_set_edit", path, _edits[path].current, saves)


## For a module that saved a resource file itself.
func mark_saved(p: Dictionary) -> void:
	_on_saved(load(str(p.path)))


func _set_edit(path: String, edit: int, saves: bool) -> void:
	var state: Dictionary = _edits[path]
	state.current = edit
	state.erase("values")
	if saves:
		state.saved = edit
		state.disk = FileAccess.get_sha256(path)
		_outside.file_written()
		return
	# Undo can reach the old saved version after another writer replaced the file.
	if edit == state.saved and state.disk != FileAccess.get_sha256(path):
		state.saved = -1
	if edit == state.saved or not ResourceLoader.has_cached(path):
		return
	var res: Resource = load(path)
	var values: Dictionary = {}
	for info: Dictionary in res.get_property_list():
		if int(info.usage) & PROPERTY_USAGE_STORAGE and not str(info.name) in ["script", "resource_path"]:
			values[info.name] = res.get(info.name)
	state.values = values


## On window focus Godot reloads the same object before notifying plugins. Put the live
## properties back without changing the file or the undo position.
func _on_reload(paths: PackedStringArray) -> void:
	for path: String in paths:
		_note_reload(path)
		if not _edits.has(path):
			continue
		var state: Dictionary = _edits[path]
		if state.current == state.saved:
			state.disk = FileAccess.get_sha256(path)
		elif state.has("values") and ResourceLoader.has_cached(path):
			var res: Resource = load(path)
			for key: String in state.values:
				res.set(key, state.values[key])
			res.emit_changed()


func _on_saved(res: Resource, digest: String = "") -> void:
	# With a digest the file was only compared, not written. Undo does not touch script text.
	if digest.is_empty() and not res is Script:
		_outside.file_written()
	var path: String = res.resource_path
	if _edits.has(path):
		_edits[path].erase("values")
		_edits[path].saved = _edits[path].current
		_edits[path].disk = digest if not digest.is_empty() else FileAccess.get_sha256(path)


## Godot writes edited resources alongside a scene without emitting resource_saved.
## A file changed by someone else must still match the live copy to count as saved.
func _after_scene_save(_scene: String) -> void:
	for path: String in unsaved({}):
		if not FileAccess.file_exists(path) or not ResourceLoader.has_cached(path):
			continue
		var live: Resource = load(path)
		var digest: String = _matching_hash(path, live)
		if not digest.is_empty():
			_on_saved(live, digest)


func _begin_request(peer: int, method: String) -> void:
	_peer = peer
	if method == "editor.cached_files":
		_before_reload[peer] = {}


func _forget(peer: int) -> void:
	_before_reload.erase(peer)


func _note_reload(path: String, digest: String = "") -> void:
	for paths: Dictionary in _before_reload.values():
		if not paths.has(path):
			paths[path] = digest


## Only acknowledge additional writes if the cached object agrees with the file on disk.
func matching_files(p: Dictionary) -> Dictionary:
	var matches: Dictionary = {}
	var prior: Dictionary = _before_reload.get(_peer, {})
	_before_reload.erase(_peer)
	if p.paths.is_empty():
		return matches
	var scenes: Dictionary = ctx.server.methods["files.saved"].call({"hashes": true})
	for path: String in p.paths:
		if path.get_extension().to_lower() in ["tscn", "scn"]:
			if scenes.has(path):
				matches[path] = scenes[path]
		elif prior.has(path):
			matches[path] = prior[path]
		elif ResourceLoader.has_cached(path):
			matches[path] = _matching_hash(path, load(path))
	return matches


func _matching_hash(path: String, live: Resource) -> String:
	var digest: String = FileAccess.get_sha256(path)
	if digest.is_empty():
		return ""
	var disk: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if McpResourceDiff.for_file(path).matches(disk, live) and FileAccess.get_sha256(path) == digest:
		return digest
	return ""


## Resources with unsaved MCP edits, and those of `paths` that replacing their file would take an
## outside change from. Its action does not name the file, so while one is unsaved every loaded
## resource that differs from its file counts.
func unsaved(p: Dictionary) -> Array:
	var paths: Array = []
	for path: String in _edits:
		if _edits[path].current != _edits[path].saved:
			paths.append(path)
	if not _outside.action.is_empty():
		for path: String in p.get("paths", []):
			if (
				path.get_extension().to_lower() in ["tres", "res", "meshlib"]
				and not paths.has(path)
				and ResourceLoader.has_cached(path)
				and _matching_hash(path, load(path)).is_empty()
			):
				paths.append(path)
	return paths


## Name of the last unsaved change to a resource made outside MCP, or "".
func unsaved_action(_p: Dictionary) -> String:
	return _outside.action


func conflicts(p: Dictionary) -> Array:
	var paths: Array = []
	for path: String in unsaved({}):
		var digest: String = _edits[path].disk
		# The first edit may have found unsaved Inspector changes, not an outside write.
		if digest.is_empty():
			if not p.get("disk_only", false):
				paths.append(path)
		elif digest != FileAccess.get_sha256(path):
			paths.append(path)
	return paths


func _refuse_save(path: String, changed: bool) -> Dictionary:
	var reason: String = "changed on disk" if changed else "differs from disk"
	return ctx.err(
		(
			"%s %s; use godot_resource read {reload: true, discard: true} to keep the file"
			+ " or save {overwrite: true} to keep the editor copy."
		)
		% [path, reason]
	)


func check_save(p: Dictionary) -> Dictionary:
	for path: String in conflicts({}):
		if not p.has("path") or path == p.path:
			return _refuse_save(path, not _edits[path].disk.is_empty())
	return {}


func refresh(p: Dictionary) -> void:
	var path: String = str(p.path)
	# A worker's scan may include a genuine scene save. Compare before replacing the cache.
	if not _before_reload.is_empty() and path.get_extension().to_lower() in ["tres", "res"]:
		_note_reload(path, _matching_hash(path, load(path)))
	ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	_outside.file_written()
	if _edits.has(path):
		_edits[path].disk = FileAccess.get_sha256(path)


## A new resource of `type` (built-in class or class_name) with `values` set. Shared with the
## editor-less create (core/headless.gd). Returns it or an error.
static func make(c: Object, type: String, values: Dictionary) -> Variant:
	var made: Variant = Common.new_resource(c, type)
	if c.is_err(made):
		return made
	for key: String in values:
		var e: Variant = Common.set_now(c, made, str(key), values[key])
		if c.is_err(e):
			return e
	return made


func methods() -> Dictionary:
	return {
		"resource.prepare_quit": prepare_quit,
		"resource.track_edit": track_edit,
		"resource.mark_saved": mark_saved,
		"resource.matching_files": matching_files,
		"resource.unsaved": unsaved,
		"resource.unsaved_action": unsaved_action,
		"resource.conflicts": conflicts,
		"resource.check_save": check_save,
		"resource.refresh": refresh,
		"resource.read": read,
		"resource.create": create,
		"resource.edit": edit,
		"resource.save": save,
		"resource.duplicate": duplicate,
		"resource.diff": diff,
	}


func read(p: Dictionary) -> Variant:
	var path: String = ctx.normalize_path(str(p.get("path", "")))
	var file: bool = path.get_extension().to_lower() in ["tres", "res"] and not p.has("property")
	if p.get("reload", false):
		if not file:
			return ctx.err("Pass the path of a .tres or .res to reload.")
		var disk: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if disk == null:
			return ctx.err("Cannot load %s; fix the file before reloading." % path)
		if ResourceLoader.has_cached(path) and not p.get("discard", false):
			if unsaved({}).has(path) or not McpResourceDiff.for_file(path).matches(disk, load(path)):
				return ctx.err(
					"%s has live changes; save them first or pass discard: true." % path
				)
		_note_reload(path)
		var fresh: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
		if fresh == null:
			return ctx.err("Cannot reload %s; check the Output panel." % path)
	var t: Variant = Common.target(ctx, p)
	if ctx.is_err(t):
		return t
	var res: Resource = t.res
	var out: Dictionary = {"type": res.get_class()}
	var script: Script = res.get_script()
	if script != null:
		var name: String = str(script.get_global_name())
		out.script = name if not name.is_empty() else script.resource_path
	out.properties = Common.props(ctx, res, bool(p.get("verbose", false)))
	# A live read only acknowledges disk bytes if that is what the agent actually saw.
	if file:
		var digest: String = _matching_hash(path, res)
		var pending: bool = unsaved({}).has(path)
		if not digest.is_empty():
			if p.get("reload", false) or not pending:
				_on_saved(res, digest)
			out._read = [path, digest]
		elif p.get("reload", false):
			return ctx.err(
				"Could not verify the reload of %s; compare with godot_resource diff." % path
			)
		elif not pending or conflicts({}).has(path):
			out._read = [path, null]
			out.warning = "%s differs from disk; compare with godot_resource diff before saving." % path
	return out


## Saves a new resource file as one undo step (undo deletes the file, or with `replace` saves the
## old resource back), so a failed batch leaves no file behind. The server backs the path up first
## (ctx.check_saves).
func create(p: Dictionary) -> Variant:
	var path: String = ctx.normalize_path(str(p.path))
	var replace: bool = FileAccess.file_exists(path)
	var refused: Variant = refuse_existing(ctx, path, bool(p.get("replace", false)))
	if ctx.is_err(refused):
		return refused
	if replace and unsaved({"paths": [path]}).has(path):
		return ctx.err("%s has unsaved edits; save or undo them before replacing it." % path)
	var made: Variant = make(ctx, str(p.type), p.get("values", {}))
	if ctx.is_err(made):
		return made
	# Reloading the live object in place must leave the undo copy untouched.
	var old: Resource = null
	if replace and ResourceLoader.exists(path):
		old = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if replace and old == null:
		return ctx.err("Cannot load %s for undo; repair it before replacing it." % path)
	var backup: Dictionary = ctx.check_saves([path])
	if not backup.is_empty():
		return backup
	var uid: int = Common.file_uid(path) if replace else ResourceUID.INVALID_ID
	var e: Variant = _save_new(made, path, uid, replace)
	if ctx.is_err(e):
		return e
	var ur: EditorUndoRedoManager = ctx.begin(("replace %s" if replace else "create %s") % path)
	ur.add_do_method(self, "_save_new", made, path, uid, replace)
	if old != null:
		ur.add_undo_method(self, "_save_new", old, path, uid, true)
		ur.add_undo_reference(old)
	else:
		ur.add_undo_method(self, "_delete_new", path)
	ctx.commit(path, false)
	return created(ctx, made, path, str(p.type), replace, bool(p.get("verbose", false)))


## Refuses an existing `path` unless `replace`. Returns null or an error.
static func refuse_existing(c: Object, path: String, replace: bool) -> Variant:
	if FileAccess.file_exists(path) and not replace:
		return c.err(
			(
				'%s already exists; change it with action "edit", or pass replace: true to rewrite'
				+ " it, keeping its uid."
			)
			% path
		)
	return null


## Result of create, shared with core/headless.gd.
static func created(
	c: Object, made: Resource, path: String, type: String, replaced: bool, verbose: bool
) -> Dictionary:
	var out: Dictionary = {"created": path, "type": type}
	if replaced:
		out.replaced = true
	if verbose:
		out.properties = Common.props(c, made)
	return out


func edit(p: Dictionary) -> Variant:
	if p.has("property"):
		var holder: Variant = _holder(p)
		if ctx.is_err(holder):
			return holder
		var obj: Object = holder[0]
		# The holder is saved along with the resource, so its script matters too.
		var checked: Dictionary = ctx.check_script(obj, str(p.property))
		if ctx.is_err(checked):
			return checked
		var typed: bool = typeof(p.get("values")) == TYPE_DICTIONARY and p.values.has("type")
		if (
			typed
			and Common.has_property(obj, str(p.property))
			and obj.get(str(p.property)) == null
		):
			return _create_in(p, obj, str(holder[1]))
	var t: Variant = Common.target(ctx, p)
	if ctx.is_err(t):
		return t
	var res: Resource = t.res
	var parsed: Variant = Common.parse_values(ctx, res, p.get("values", {}), t.label)
	if ctx.is_err(parsed):
		return parsed
	if parsed.is_empty():
		return ctx.err("Pass values: {property: value} to change.")
	for prop: String in parsed:
		var kept: Dictionary = Common.check_kept(ctx, res, prop, "%s:%s" % [t.label, prop])
		if ctx.is_err(kept):
			return kept
	var holder: Object = _context(p, res)
	var ur: EditorUndoRedoManager = ctx.begin("edit %s" % t.label, holder)
	Common.add_props(ur, res, parsed)
	var file: String = _file_of(holder if holder is Resource else res)
	ctx.commit(file)
	var changed: Array = parsed.keys().map(
		func(prop: String) -> String: return "%s:%s" % [t.label, prop]
	)
	return _edited(p, changed, file)


## Saves a resource file; a scene path saves that open scene (with its built-in resources).
func save(p: Dictionary) -> Variant:
	var path: String = ctx.normalize_path(str(p.path))
	if path.get_extension().to_lower() in ["tscn", "scn"]:
		if not ctx.open_scene_paths().has(path):
			return ctx.err("%s is not open in the editor; nothing to save." % path)
		return await ctx.server.methods["editor.save"].call(
			{"scene": path, "overwrite": p.get("overwrite", false)}
		)
	if not ResourceLoader.exists(path):
		return ctx.err("Resource %s does not exist; create it first." % path)
	var res: Resource = load(path)
	if res == null:
		return ctx.err("Cannot load %s; fix the file before saving." % path)
	var checked: Dictionary = ctx.check_script(res)
	if ctx.is_err(checked):
		return checked
	if not p.get("overwrite", false):
		if unsaved({}).has(path):
			var conflict: Dictionary = check_save({"path": path})
			if ctx.is_err(conflict):
				return conflict
		elif _matching_hash(path, res).is_empty():
			return _refuse_save(path, false)
	var e: Variant = Common.save(ctx, res, path)
	if ctx.is_err(e):
		return e
	_on_saved(res)
	return {"saved": path}


func duplicate(p: Dictionary) -> Variant:
	var t: Variant = Common.target(ctx, p)
	if ctx.is_err(t):
		return t
	var checked: Dictionary = ctx.check_script(t.res)
	if ctx.is_err(checked):
		return checked
	var to: String = ctx.normalize_path(str(p.get("to", "")))
	if FileAccess.file_exists(to):
		return ctx.err('%s already exists; pick another "to" path.' % to)
	var copy: Resource = t.res.duplicate(bool(p.get("deep", false)))
	var e: Variant = Common.save(ctx, copy, to)
	if ctx.is_err(e):
		return e
	ctx.session.count_edit(to)
	return {"created": to}


func diff(p: Dictionary) -> Variant:
	for key: String in ["path", "to"]:
		if p.has(key) and ctx.normalize_path(str(p[key])).get_extension().to_lower() in ["tscn", "scn"]:
			return ctx.err(
				"Use godot_scene diff for saved scenes or godot_scene read for the live tree."
			)
	var a: Variant = Common.target(ctx, p)
	if ctx.is_err(a):
		return a
	var b: Variant = Common.target(ctx, {"path": p.get("to", "")}) if p.has("to") else _on_disk(p)
	if ctx.is_err(b):
		return b
	if not p.has("to"):
		# Disk first: the changes read [on disk, live].
		var live: Variant = a
		a = b
		b = live
	var comparison: McpResourceDiff = (
		McpResourceDiff.new()
		if p.has("to")
		else McpResourceDiff.for_file(ctx.normalize_path(str(p.path)))
	)
	var out: Dictionary = {"same": comparison.matches(a.res, b.res)}
	if a.res.get_class() != b.res.get_class():
		out.type = [a.res.get_class(), b.res.get_class()]
	if not comparison.changes.is_empty():
		out.changes = {}
		for path: String in comparison.changes:
			var values: Array = comparison.changes[path]
			out.changes[path] = values.map(_display)
	return out


func _display(value: Variant) -> Variant:
	return Common.summary(value) if McpResourceDiff.builtin(value) else ctx.out(value)


## The file at `path` as saved on disk (not the editor's live copy), descending into `property`.
func _on_disk(p: Dictionary) -> Variant:
	if not p.has("path"):
		return ctx.err("Pass to: the resource to compare with, or path alone to compare with disk.")
	var path: String = ctx.normalize_path(str(p.path))
	var disk: Resource = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if disk == null:
		return ctx.err("%s failed to load from disk; check it with godot_validate." % path)
	var prop: String = str(p.get("property", ""))
	if not prop.is_empty():
		var sub: Variant = disk.get(prop)
		if not sub is Resource:
			return ctx.err("%s:%s holds no resource on disk; compare after saving." % [path, prop])
		disk = sub
	return {"res": disk, "label": path}


func _save_new(res: Resource, path: String, uid: int, replace: bool) -> Variant:
	var err: Variant = Common.save(ctx, res, path, uid, replace)
	if ctx.is_err(err):
		return err
	var saved: Resource = load(path) if replace else res
	if saved == null:
		return ctx.err("Saved %s but could not reload it; check the editor errors." % path)
	_on_saved(saved)
	return null


func _delete_new(path: String) -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	EditorInterface.get_resource_filesystem().update_file(path)


## [object, label] of the node or resource file that holds `property`, or an error.
func _holder(p: Dictionary) -> Variant:
	if p.has("path"):
		var t: Variant = Common.target(ctx, {"path": p.path})
		return t if ctx.is_err(t) else [t.res, t.label]
	var t: Array = ctx.target(p)
	return t[0] if ctx.is_err(t[0]) else [t[1], ctx.rel(t[0], t[1])]


## Puts a new resource built from `values` ({"type": …, props}) into the empty `property`.
func _create_in(p: Dictionary, obj: Object, label: String) -> Variant:
	var prop: String = str(p.property)
	var parsed: Dictionary = Common.value_for(ctx, obj, prop, p.values)
	if ctx.is_err(parsed):
		return ctx.err("%s:%s: %s" % [label, prop, parsed._error])
	var made: Resource = parsed.value
	var info: Dictionary = Common.Value.property_info(obj, prop)
	if int(info.hint) == PROPERTY_HINT_RESOURCE_TYPE and not str(info.hint_string).is_empty():
		var fits: bool = Array(str(info.hint_string).split(",")).any(
			func(cls: String) -> bool: return made.is_class(cls.strip_edges())
		)
		if not fits:
			return ctx.err(
				"%s:%s needs a %s, not a %s." % [label, prop, info.hint_string, made.get_class()]
			)
	var holder: Object = EditorInterface.get_edited_scene_root() if obj is Node else obj
	var ur: EditorUndoRedoManager = ctx.begin("create %s in %s:%s" % [made.get_class(), label, prop], holder)
	ur.add_do_property(obj, prop, made)
	ur.add_do_reference(made)
	ur.add_undo_property(obj, prop, null)
	var file: String = _file_of(holder if holder is Resource else made)
	ctx.commit(file)
	return _edited(p, ["%s:%s" % [label, prop]], file)


## Defer saving until the whole batch has succeeded.
func _edited(p: Dictionary, changed: Array, file: String) -> Dictionary:
	var out: Dictionary = {"changed": changed, "saved": false}
	if p.get("save", false):
		out._save = file
	return out


## Undo history: the scene for node-held resources, else the file. A sub-resource (`property`)
## made this session has no path yet, and as its own context it would land in the open scene's
## history.
func _context(p: Dictionary, res: Resource) -> Object:
	if p.has("node") and not p.has("path"):
		return EditorInterface.get_edited_scene_root()
	return load(ctx.normalize_path(str(p.path))) if p.has("property") else res


func _file_of(res: Resource) -> String:
	var path: String = res.resource_path
	if path.is_empty():
		return ctx.current_scene_path()
	return path.get_slice("::", 0)
