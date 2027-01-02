@tool
extends RefCounted
## Scene-level work in the editor: the node list of a scene (filters, pages), save, save-as,
## instancing another scene as a child, opening a scene, and checking node types for new scenes.

const McpScriptErrors := preload("res://addons/godot_mcp/editor/content/script_errors.gd")
const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const NodeOps := preload("res://addons/godot_mcp/editor/node.gd")

var ctx: McpContext


## Nodes under `start` (pre-order) that the scene dock shows and that match the filters in `p`
## (type, name, group, script).
static func select(root: Node, start: Node, p: Dictionary) -> Array[Node]:
	var out: Array[Node] = []
	var stack: Array[Node] = [start]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for i: int in range(n.get_child_count() - 1, -1, -1):
			var child: Node = n.get_child(i)
			if listed(root, child):
				stack.append(child)
		if matches(n, p):
			out.append(n)
	return out


## Nodes the scene dock shows: own nodes, instance roots, and children of editable instances.
static func listed(root: Node, n: Node) -> bool:
	return edit_owner(root, n) == root


## The scene that would store an override, or null for a node without an owner.
static func edit_owner(root: Node, n: Node) -> Node:
	var owner: Node = n.owner
	while owner != null and owner != root and root.is_editable_instance(owner):
		owner = owner.owner
	return owner


static func matches(n: Node, p: Dictionary) -> bool:
	var type: String = str(p.get("type", ""))
	if not type.is_empty() and not n.is_class(type) and not script_is(n, type):
		return false
	var name: String = str(p.get("name", ""))
	if not name.is_empty() and not (String(n.name).matchn(name) or String(n.name).containsn(name)):
		return false
	var group: String = str(p.get("group", ""))
	if not group.is_empty() and not n.is_in_group(group):
		return false
	var script_filter: String = str(p.get("script", ""))
	if not script_filter.is_empty():
		var s: Variant = n.get_script()
		if not s is Script:
			return false
		if (
			not (s as Script).resource_path.containsn(script_filter)
			and not script_is(n, script_filter)
		):
			return false
	return true


## True if the node's script (or a script it extends) is the global class `type`.
static func script_is(n: Object, type: String) -> bool:
	var path: String = NodeOps.global_class_path(type)
	if path.is_empty():
		return false
	var s: Variant = n.get_script()
	while s is Script:
		if (s as Script).resource_path == path:
			return true
		s = (s as Script).get_base_script()
	return false


func methods() -> Dictionary:
	return {
		"scene.read": read,
		"scene.save": save,
		"scene.save_as": save_as,
		"scene.instantiate": instantiate,
		"scene.open": open,
		"scene.resolve_type": resolve_type,
	}


## Nodes in pre-order, flat: {path, type, script?, groups?, instance?, unique?}.
func read(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var start: Node = t[1]
	var limit: int = int(p.get("limit", 100))
	var offset: int = int(p.get("offset", 0))
	var found: Array[Node] = select(root, start, p)
	var rows: Array = []
	for i: int in range(offset, mini(offset + limit, found.size())):
		rows.append(_row(root, found[i]))
	var total: int = found.size()
	var out: Dictionary = {"scene": (root as Node).scene_file_path, "total": total, "nodes": rows}
	if offset + rows.size() < total:
		out.next_offset = offset + rows.size()
	return out


func save(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var path: String = (root as Node).scene_file_path
	if path.is_empty():
		return ctx.err("This scene was never saved; use action save_as with a path.")
	var conflict: Dictionary = ctx.check_scene_save([path], p)
	if ctx.is_err(conflict):
		return conflict
	var others: Array = ctx.server.methods["files.edited_by_others"].call({"paths": [path]})
	# with_preview=false: the thumbnail needs a renderer and fails in headless editors.
	EditorInterface.save_scene_as(path, false)
	if not ctx.server.methods["files.saved"].call({}).has(path):
		return ctx.err("The editor did not write %s; check the Output panel." % path)
	return _saved(path, others)


func save_as(p: Dictionary) -> Variant:
	var conflict: Dictionary = ctx.check_scene_save([], p)
	if ctx.is_err(conflict):
		return conflict
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var path: String = ctx.normalize_path(str(p.get("path", "")))
	var others: Array = ctx.server.methods["files.edited_by_others"].call(
		{"paths": [(root as Node).scene_file_path]}
	)
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
		return ctx.err("Cannot create the folder for %s; check the parent path and permissions." % path)
	EditorInterface.save_scene_as(path, false)
	if not FileAccess.file_exists(path):
		return ctx.err("The editor did not write %s; check the Output panel." % path)
	return _saved(path, [path] if not others.is_empty() else [])


func instantiate(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var parent: Variant = ctx.node(root, str(p.get("parent", "")))
	if ctx.is_err(parent):
		return parent
	var path: String = ctx.normalize_path(str(p.get("path", "")))
	var packed: Variant = _packed_scene(path, (root as Node).scene_file_path)
	if ctx.is_err(packed):
		return packed
	var inst: Node = (packed as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	if inst == null:
		return ctx.err("%s failed to instantiate; open it in the editor to see the error." % path)
	var name: String = str(p.get("name", ""))
	if not name.is_empty():
		if not NodeOps.bad_name(name).is_empty():
			inst.free()
			return ctx.err(NodeOps.bad_name(name))
		inst.name = name
	var index: int = int(p.get("index", -1))
	var ur: EditorUndoRedoManager = ctx.begin("instantiate %s" % path.get_file(), root)
	ur.add_do_method(parent, "add_child", inst, true)
	if index >= 0:
		ur.add_do_method(parent, "move_child", inst, index)
	ur.add_do_method(inst, "set_owner", root)
	ur.add_do_reference(inst)
	ur.add_undo_method(parent, "remove_child", inst)
	ctx.commit((root as Node).scene_file_path)
	return {"changed": [ctx.rel(root, inst)]}


func open(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	return {"open": (root as Node).scene_file_path}


## Built-in node type (plus script for a class_name type) for a new scene; checks `script`.
func resolve_type(p: Dictionary) -> Variant:
	var made: Variant = NodeOps.make_node(str(p.get("type", "")))
	if typeof(made) == TYPE_STRING:
		return ctx.err(made)
	var n: Node = made
	var out: Dictionary = {"type": n.get_class()}
	var s: Variant = n.get_script()
	if s is Script:
		out.script = (s as Script).resource_path
	n.free()
	var wanted: String = str(p.get("script", ""))
	if not wanted.is_empty():
		wanted = ctx.normalize_path(wanted)
		if not ResourceLoader.exists(wanted):
			return ctx.err("Script %s does not exist; create it with godot_script first." % wanted)
		var start: int = McpScriptErrors.cursor()
		var loaded: Variant = load(wanted)
		if not loaded is Script:
			return ctx.err("%s is not a script." % wanted)
		var base: StringName = (loaded as Script).get_instance_base_type()
		if base.is_empty():
			return ctx.err(McpScriptErrors.invalid_base(wanted, start))
		if not ClassDB.is_parent_class(out.type, base):
			return ctx.err("%s extends %s, which a %s root is not." % [wanted, base, out.type])
		out.script = wanted
	return out


func _row(root: Node, n: Node) -> Dictionary:
	var row: Dictionary = {"path": ctx.rel(root, n), "type": n.get_class()}
	var s: Variant = n.get_script()
	if s is Script:
		row.script = (s as Script).resource_path
	var groups: Array = []
	for group: StringName in n.get_groups():
		if not String(group).begins_with("_"):
			groups.append(str(group))
	if not groups.is_empty():
		row.groups = groups
	if n != root and not n.scene_file_path.is_empty():
		row.instance = n.scene_file_path
	if n.unique_name_in_owner:
		row.unique = true
	return row


## The server keeps `others` (see files.gd edited_by_others) with the session backup.
func _saved(path: String, others: Array) -> Dictionary:
	var out: Dictionary = {"saved": path}
	if not others.is_empty():
		out.others = others
	return out


## The PackedScene at `path` to instance into the scene saved at `into`, or an error.
func _packed_scene(path: String, into: String) -> Variant:
	if path == into:
		return ctx.err("A scene cannot contain itself.")
	if not ResourceLoader.exists(path):
		return ctx.err("Scene %s does not exist." % path)
	var packed: Variant = load(path)
	if not packed is PackedScene:
		return ctx.err("%s is not a scene." % path)
	return packed
