@tool
extends RefCounted
## Helpers shared by every editor handler module (editor/*.gd). Each module gets this as `ctx`.

const McpServer := preload("res://addons/godot_mcp/core/server.gd")
const McpSession := preload("res://addons/godot_mcp/core/session.gd")
const McpDebugger := preload("res://addons/godot_mcp/core/debugger.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")

var plugin: EditorPlugin
var server: McpServer
var session: McpSession
var debugger: McpDebugger

## Scenes the agent opened in a tab (path -> the scene that was current before), so they can be
## closed again after saving (godot_editor save/save_all close: true).
var opened_by_agent: Dictionary = {}

## res:// files the server backed up for the request that is running (editor/files.gd backed_up).
var saves_backed_up: PackedStringArray = PackedStringArray()

## Set while a batch runs: every action merges into one undo step with this name.
var _batch_name: String = ""
## History id -> its version before the batch first changed it. A batch over several scenes has
## an undo step in each scene's history; a failed batch undoes all of them.
var _batch_versions: Dictionary = {}
var _batch_count: int = 0
var _action_object: Object = null
## The request that opened a tab for an agent, so commit() knows that this very edit opened it.
var _tab_request: Dictionary = {}


## Error result. Handlers return this; the message goes to the agent verbatim.
func err(message: String) -> Dictionary:
	return {"_error": message}


func is_err(result: Variant) -> bool:
	return typeof(result) == TYPE_DICTIONARY and result.has("_error")


## Refuses while the object's script has errors or unsaved changes, or changed since it was loaded.
## A node's engine properties do not come from its script, so a broken or unsaved script does not
## block them. A resource is saved whole, so any edit to it needs a working script.
func check_script(obj: Object, prop: String = "") -> Dictionary:
	var script: Script = obj.get_script()
	# A fresh headless resource creation has no editor script cache.
	if script == null or server == null:
		return {}
	if obj is Node and not prop.is_empty() and _is_engine_property(obj, prop, script):
		return {}
	return server.methods["files.check_script"].call(script)


## The editor does not flag which properties come from a script. Names with a slash, such as
## "theme_override_colors/font_color", are the engine's unless a @tool script adds its own.
func _is_engine_property(obj: Object, prop: String, script: Script) -> bool:
	if prop.contains("/"):
		return not script.is_tool()
	return ClassDB.class_get_property_list(obj.get_class()).any(
		func(info: Dictionary) -> bool: return info.name == prop
	)


## Starts an undo action named "MCP: <what>". `context` picks the history (scene node or resource).
## Inside a batch every action merges into the batch's undo step in its history, whose undo ops run
## in reverse order (later edits are undone first). So an edit whose undo needs several ordered
## steps must register them as one undo call (see editor/node.gd _attach).
func begin(what: String, context: Object = null) -> EditorUndoRedoManager:
	var ur: EditorUndoRedoManager = _undo_redo()
	_action_object = context
	if not _batch_name.is_empty():
		ur.create_action("MCP: " + _batch_name, UndoRedo.MERGE_ALL, context, true)
	else:
		ur.create_action("MCP: " + what, UndoRedo.MERGE_DISABLE, context)
	# A sub-resource made in this edit (a stylebox, an atlas source) has no path yet, so Godot would
	# file its operations under the open scene and log "UndoRedo history mismatch". They belong to
	# the resource the edit is about.
	if context is Resource:
		ur.force_fixed_history()
	return ur


## Commits the action started by begin() and counts it as one agent edit of `file`. `execute`
## false: the edit is already applied (its do operations run again on redo).
## `saves`: the action writes `file` itself, so it leaves nothing unsaved.
func commit(file: String = "", execute: bool = true, saves: bool = false) -> void:
	var ur: EditorUndoRedoManager = _undo_redo()
	if not _batch_name.is_empty():
		_batch_count += 1
		# Actions without a context object (project settings, audio buses) go to the global history.
		var id: int = (
			ur.get_object_history_id(_action_object)
			if _action_object != null
			else EditorUndoRedoManager.GLOBAL_HISTORY
		)
		if not _batch_versions.has(id):
			_batch_versions[id] = ur.get_history_undo_redo(id).get_version()
	var resource: bool = file.get_extension().to_lower() in ["tres", "res"]
	if execute and resource and not saves_backed_up.has(file):
		server.methods["resource.track_edit"].call({"path": file, "saves": saves})
	ur.commit_action(execute)
	if session != null:
		session.count_edit(file if not file.is_empty() else current_scene_path())
	if not _tab_request.is_empty() and is_same(_tab_request, server._in_flight):
		server.send_event("tab_opened", {"scene": current_scene_path()}, _tab_request.peer)
		_tab_request = {}


## Call before the editor saves the scenes `paths`. Returns {}, or an error naming one that changed
## on disk since the editor loaded it, unless `params.overwrite`.
func check_scene_save(paths: Array, params: Dictionary) -> Dictionary:
	return server.methods["files.check_save"].call(
		{"paths": paths, "overwrite": params.get("overwrite", false)}
	)


## Call before an edit that also writes other resource files (ResourceSaver) changes anything.
## Returns {} when the server backed up every one of `paths`, else an error naming the rest: the
## server (editor/saving.ts editorEdit) backs them up and repeats the call.
func check_saves(paths: Array) -> Dictionary:
	var missing: Array = paths.filter(
		func(path: String) -> bool: return not saves_backed_up.has(path)
	)
	if missing.is_empty():
		return {}
	var message: String = (
		"Back up %s before this edit saves them; the godot-mcp server does that and retries by itself."
		% JSON.stringify(missing)
	)
	return {"_error": message, "needs_backup": missing}


## Runs several editor methods as one undo step per history (scene) they change; if one fails, the
## earlier ones are undone in every history.
func run_batch(ops: Array, name: String) -> Variant:
	_batch_name = "%s #%d" % [name, Time.get_ticks_msec()]
	_batch_versions = {}
	_batch_count = 0
	var results: Array = []
	var failure: Dictionary = {}
	for i: int in ops.size():
		var op: Dictionary = ops[i]
		var method: String = str(op.get("method", ""))
		if not server.methods.has(method):
			failure = err("ops[%d]: unknown method %s." % [i, method])
			break
		var result: Variant = await server.methods[method].call(op.get("params", {}))
		if is_err(result):
			failure = result.duplicate()
			failure._error = "ops[%d] failed: %s" % [i, result._error]
			break
		results.append(result)
	var committed: int = _batch_count
	var versions: Dictionary = _batch_versions
	_batch_name = ""
	if failure.is_empty():
		return {"ops": results.size(), "results": results}
	# Latest history first; inside one, undo until it is back where the batch found it (an op that
	# took over 800 ms starts a new, unmerged action).
	var ids: Array = versions.keys()
	ids.reverse()
	for id: int in ids:
		var history: UndoRedo = _undo_redo().get_history_undo_redo(id)
		while history.get_version() > int(versions[id]) and history.undo():
			pass
		# Redo would bring the undone ops back. A new action discards them; undone itself, it leaves
		# the scene as unchanged as before the batch.
		history.create_action("MCP: undone batch")
		history.commit_action()
		history.undo()
	failure._error += (
		" Earlier ops were undone; nothing was applied."
		if committed > 0
		else " Nothing was applied."
	)
	return failure


## res:// path of the scene being edited, or "".
func current_scene_path() -> String:
	var root: Node = EditorInterface.get_edited_scene_root()
	return root.scene_file_path if root != null else ""


## Paths of the open scene tabs. Godot 4.7's get_open_scenes() (and get_unsaved_scenes()) keep a
## tab's old path after a save as; the tabs' roots (Godot 4.6+) have the one it saves to.
func open_scene_paths() -> PackedStringArray:
	if not EditorInterface.has_method("get_open_scene_roots"):
		return EditorInterface.get_open_scenes()
	var out: PackedStringArray = PackedStringArray()
	for root: Node in EditorInterface.call("get_open_scene_roots"):
		if root != null:
			out.append(root.scene_file_path)
	return out


## Reloads the open scene `path` from disk, dropping its unsaved edits. Returns false if the editor
## did not: before Godot 4.7 it ignores a reload while it still switches tabs, also for another one.
func reload_tab(path: String) -> bool:
	var closed: Array[String] = []
	var collect: Callable = func(scene: String) -> void: closed.append(scene)
	# A reload closes the tab and opens it again.
	plugin.scene_closed.connect(collect)
	for i: int in 30:
		EditorInterface.reload_scene_from_path(path)
		if closed.has(path):
			break
		await plugin.get_tree().process_frame
	plugin.scene_closed.disconnect(collect)
	return closed.has(path)


## Root of a scene, opening it in the editor if needed. `path` empty: the current scene.
## Returns the root Node, or an error Dictionary.
func scene_root(path: String = "") -> Variant:
	if path.is_empty():
		var current: Node = EditorInterface.get_edited_scene_root()
		if current == null:
			return err(
				'No scene is open in the editor; pass scene: "res://….tscn" or open one with godot_editor.'
			)
		return current
	path = normalize_path(path)
	var current: Node = EditorInterface.get_edited_scene_root()
	if current != null and current.scene_file_path == path:
		return current
	if not ResourceLoader.exists(path):
		return err("Scene %s does not exist." % path)
	var opens: bool = not open_scene_paths().has(path)
	if opens:
		opened_by_agent[path] = current.scene_file_path if current != null else ""
	EditorInterface.open_scene_from_path(path)
	current = EditorInterface.get_edited_scene_root()
	if current == null or current.scene_file_path != path:
		return err("Could not open %s in the editor; check it loads without errors." % path)
	# Closing a tab needs Godot 4.5+.
	if opens and EditorInterface.has_method("close_scene"):
		_tab_request = server._in_flight
	return current


## Accepts res://, uid:// or project-relative paths.
func normalize_path(path: String) -> String:
	if path.begins_with("uid://"):
		var id: int = ResourceUID.text_to_id(path)
		if ResourceUID.has_id(id):
			return ResourceUID.get_id_path(id)
		return path
	if not path.begins_with("res://") and not path.begins_with("user://"):
		return "res://" + path.trim_prefix("/")
	return path


## Node at `path` (relative to the scene root; "" or "." is the root). Returns Node or an error.
func node(root: Node, path: String) -> Variant:
	if path.is_empty() or path == "." or path == root.name:
		return root
	var found: Node = root.get_node_or_null(NodePath(path))
	if found != null:
		return found
	var hint: String = _closest_path(root, path)
	if hint.is_empty():
		return err('Node "%s" not found in %s.' % [path, root.scene_file_path])
	return err('Node "%s" not found. Did you mean "%s"?' % [path, hint])


## [scene root, node] for p.scene and p.node, or [error, null].
func target(p: Dictionary) -> Array:
	var root: Variant = scene_root(str(p.get("scene", "")))
	if is_err(root):
		return [root, null]
	var n: Variant = node(root, str(p.get("node", "")))
	if is_err(n):
		return [n, null]
	return [root, n]


## The node of p.scene and p.node, or an error.
func target_node(p: Dictionary) -> Variant:
	var t: Array = target(p)
	return t[0] if is_err(t[0]) else t[1]


## Vector2i from [x, y] or literal text ("Vector2i(1, 2)"), or an error.
func vec2i(raw: Variant) -> Variant:
	if typeof(raw) == TYPE_ARRAY and raw.size() == 2:
		return Vector2i(int(raw[0]), int(raw[1]))
	if raw == null:
		return err("Missing coordinates.")
	var parsed: Dictionary = parse(raw, TYPE_VECTOR2I)
	if is_err(parsed):
		return parsed
	return parsed.value


## File a resource is saved in: its own file, or the open scene for an embedded one.
func file_of(res: Resource) -> String:
	var path: String = res.resource_path
	if path.is_empty() or path.contains("::"):
		return current_scene_path()
	return path


## Path of `n` relative to the scene root ("." for the root).
func rel(root: Node, n: Node) -> String:
	return "." if n == root else str(root.get_path_to(n))


## Wire value of any Variant (see core/value.gd).
func out(value: Variant) -> Variant:
	return Value.to_json(value)


## Parses a wire value for `property` of `obj`. Returns {"value": v} or {"_error": message}.
func parse_for(obj: Object, property: String, raw: Variant) -> Dictionary:
	return Value.for_property(obj, property, raw)


## Parses a wire value with no type information. Returns {"value": v} or {"_error": message}.
func parse(raw: Variant, hint_type: int = TYPE_NIL) -> Dictionary:
	return Value.from_json(raw, hint_type)


## Waits for the next drawn frame. In low-processor mode (an idle editor, or a game that enables
## it) Godot draws only when something changed, so a plain wait on frame_post_draw can hang.
func drawn_frame() -> void:
	var low: bool = OS.low_processor_usage_mode
	OS.low_processor_usage_mode = false
	await RenderingServer.frame_post_draw
	OS.low_processor_usage_mode = low


func _undo_redo() -> EditorUndoRedoManager:
	return plugin.get_undo_redo()


func _closest_path(root: Node, wanted: String) -> String:
	var tail: String = wanted.get_file() if wanted.contains("/") else wanted
	var best: String = ""
	var best_score: float = 0.0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c: Node in n.get_children():
			stack.append(c)
		var score: float = String(n.name).similarity(tail)
		if score > best_score:
			best_score = score
			best = rel(root, n)
	return best if best_score > 0.5 else ""
