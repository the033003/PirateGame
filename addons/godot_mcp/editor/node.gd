@tool
extends RefCounted
## Structural node edits in the edited scene: add, delete, duplicate, rename, reparent, move,
## groups, metadata, script, owner, editable children and unique names. Each is one undo action.

const McpScriptErrors := preload("res://addons/godot_mcp/editor/content/script_errors.gd")
const McpContext := preload("res://addons/godot_mcp/core/context.gd")

var ctx: McpContext


## A new node of a built-in class or a global script class (class_name). Returns the Node or an
## error message String.
static func make_node(type: String) -> Variant:
	if ClassDB.class_exists(type):
		if not ClassDB.is_parent_class(type, "Node"):
			return "%s is not a Node type." % type
		if not ClassDB.can_instantiate(type):
			return "%s is abstract; pick a concrete type." % type
		return ClassDB.instantiate(type)
	var path: String = global_class_path(type)
	if path.is_empty():
		return (
			'Unknown node type "%s"; use a Godot class like Node2D or a class_name from your scripts.'
			% type
		)
	var start: int = McpScriptErrors.cursor()
	var script: Script = load(path)
	var base: StringName = script.get_instance_base_type() if script != null else &""
	if base.is_empty():
		return McpScriptErrors.invalid_base(path, start)
	if not ClassDB.is_parent_class(base, "Node"):
		return "%s (%s) does not extend Node." % [type, path]
	var node: Node = ClassDB.instantiate(base)
	node.set_script(script)
	return node


static func global_class_path(type: String) -> String:
	for info: Dictionary in ProjectSettings.get_global_class_list():
		if str(info.get("class", "")) == type:
			return str(info.get("path", ""))
	return ""


## Error text if `name` is not a valid node name, else "".
static func bad_name(name: String) -> String:
	if name.is_empty():
		return "Node names cannot be empty."
	if name.validate_node_name() != name:
		return 'Node name "%s" contains a character Godot does not allow (. : @ / " %%).' % name
	return ""


## `node` and every descendant whose owner is `root` (they lose the owner when detached).
static func owned_subtree(root: Node, node: Node) -> Array[Node]:
	var out: Array[Node] = []
	var stack: Array[Node] = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.owner == root:
			out.append(n)
		for c: Node in n.get_children():
			stack.append(c)
	return out


## Stored values of the properties `n`'s script declares. set_script() starts a fresh instance
## with the script's defaults, so undoing a detach or replace has to give these back.
static func _script_values(n: Node) -> Dictionary:
	var out: Dictionary = {}
	var script: Script = n.get_script()
	if script == null:
		return out
	for info: Dictionary in script.get_script_property_list():
		if int(info.usage) & PROPERTY_USAGE_STORAGE:
			out[info.name] = n.get(info.name)
	return out


## {name: "type class_name"} of the stored properties a script declares (inherited ones included).
static func _declared(script: Script) -> Dictionary:
	var out: Dictionary = {}
	for info: Dictionary in script.get_script_property_list():
		if int(info.usage) & PROPERTY_USAGE_STORAGE:
			out[info.name] = "%d %s" % [info.type, info.class_name]
	return out


func methods() -> Dictionary:
	return {
		"node.add": add,
		"node.delete": delete,
		"node.duplicate": duplicate,
		"node.rename": rename,
		"node.reparent": reparent,
		"node.move": move,
		"node.group": group,
		"node.meta": meta,
		"node.script": attach_script,
		"node.owner": change_owner,
		"node.editable": editable,
		"node.unique": unique,
	}


func add(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var parent: Variant = ctx.node(root, str(p.get("parent", "")))
	if ctx.is_err(parent):
		return parent
	var type: String = str(p.get("type", ""))
	var name: String = str(p.get("name", ""))
	if not name.is_empty() and not bad_name(name).is_empty():
		return ctx.err(bad_name(name))
	var made: Variant = make_node(type)
	if typeof(made) == TYPE_STRING:
		return ctx.err(made)
	var n: Node = made
	if not str(p.get("script", "")).is_empty():
		var script: Variant = _load_script(str(p.script), n, type)
		if ctx.is_err(script):
			n.free()
			return script
		n.set_script(script)
	n.name = name if not name.is_empty() else type
	var index: int = int(p.get("index", -1))
	var ur: EditorUndoRedoManager = ctx.begin("add %s" % n.name, root)
	ur.add_do_method(parent, "add_child", n, true)
	if index >= 0:
		ur.add_do_method(parent, "move_child", n, index)
	ur.add_do_method(n, "set_owner", root)
	ur.add_do_reference(n)
	ur.add_undo_method(parent, "remove_child", n)
	ctx.commit(root.scene_file_path)
	return {"changed": [ctx.rel(root, n)]}


func delete(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	if n == root:
		return ctx.err(
			"The scene root cannot be deleted; delete the scene file with godot_files instead."
		)
	var path: String = ctx.rel(root, n)
	var parent: Node = n.get_parent()
	var ur: EditorUndoRedoManager = ctx.begin("delete %s" % path, root)
	ur.add_do_method(parent, "remove_child", n)
	ur.add_undo_method(self, "_attach", n, parent, n.get_index(), owned_subtree(root, n), root)
	ur.add_undo_reference(n)
	ctx.commit(root.scene_file_path)
	return {"changed": [path]}


func duplicate(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	if n == root:
		return ctx.err(
			"The scene root cannot be duplicated; use godot_scene save_as to copy the scene."
		)
	var parent: Node = n.get_parent()
	if p.has("parent"):
		var picked: Variant = ctx.node(root, str(p.parent))
		if ctx.is_err(picked):
			return picked
		parent = picked
	var name: String = str(p.get("name", ""))
	if not name.is_empty() and not bad_name(name).is_empty():
		return ctx.err(bad_name(name))
	var flags: int = (
		Node.DUPLICATE_SIGNALS
		| Node.DUPLICATE_GROUPS
		| Node.DUPLICATE_SCRIPTS
		| Node.DUPLICATE_USE_INSTANTIATION
	)
	var dup: Node = n.duplicate(flags)
	var live: Array = _reset_animated(root, n, dup)
	dup.name = name if not name.is_empty() else n.name
	var ur: EditorUndoRedoManager = ctx.begin("duplicate %s" % ctx.rel(root, n), root)
	ur.add_do_method(parent, "add_child", dup, true)
	if parent == n.get_parent():
		ur.add_do_method(parent, "move_child", dup, n.get_index() + 1)
	for o: Node in owned_subtree(root, n):
		var copy: Node = dup if o == n else dup.get_node_or_null(n.get_path_to(o))
		if copy != null:
			ur.add_do_method(copy, "set_owner", root)
	ur.add_do_reference(dup)
	ur.add_undo_method(parent, "remove_child", dup)
	ctx.commit(root.scene_file_path)
	var out: Dictionary = {"changed": [ctx.rel(root, dup)]}
	if not live.is_empty():
		out.copied_live = live
	return out


func rename(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var name: String = str(p.get("name", ""))
	if not bad_name(name).is_empty():
		return ctx.err(bad_name(name))
	if name == String(n.name):
		return ctx.err("The node is already named %s." % name)
	var parent: Node = n.get_parent()
	if n != root and parent.has_node(NodePath(name)):
		return ctx.err(
			"%s already has a child named %s; pick another name." % [ctx.rel(root, parent), name]
		)
	var before: String = ctx.rel(root, n)
	var ur: EditorUndoRedoManager = ctx.begin("rename %s to %s" % [before, name], root)
	ur.add_do_method(n, "set_name", name)
	ur.add_undo_method(n, "set_name", n.name)
	# The root's path is always ".", so it is reported by name.
	var label: String = String(n.name) if n == root else before
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s -> %s" % [label, name if n == root else ctx.rel(root, n)]]}


func reparent(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var picked: Variant = ctx.node(root, str(p.get("parent", "")))
	if ctx.is_err(picked):
		return picked
	var new_parent: Node = picked
	var bad: Variant = _check_reparent(root, n, new_parent)
	if ctx.is_err(bad):
		return bad
	var old_parent: Node = n.get_parent()
	var before: String = ctx.rel(root, n)
	var owned: Array[Node] = owned_subtree(root, n)
	var index: int = int(p.get("index", -1))
	var ur: EditorUndoRedoManager = ctx.begin("reparent %s to %s" % [before, ctx.rel(root, new_parent)], root)
	ur.add_do_method(old_parent, "remove_child", n)
	ur.add_do_method(new_parent, "add_child", n)
	if index >= 0:
		ur.add_do_method(new_parent, "move_child", n, index)
	for o: Node in owned:
		ur.add_do_method(o, "set_owner", root)
	ur.add_undo_method(self, "_attach", n, old_parent, n.get_index(), owned, root)
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s -> %s" % [before, ctx.rel(root, n)]]}


func move(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	if n == root:
		return ctx.err("The scene root has no siblings to move between.")
	var parent: Node = n.get_parent()
	var index: int = int(p.get("index", 0))
	var last: int = parent.get_child_count() - 1
	if index < 0 or index > last:
		return ctx.err("index must be between 0 and %d." % last)
	if index == n.get_index():
		return ctx.err("%s is already at index %d." % [ctx.rel(root, n), index])
	var ur: EditorUndoRedoManager = ctx.begin("move %s to index %d" % [ctx.rel(root, n), index], root)
	ur.add_do_method(parent, "move_child", n, index)
	ur.add_undo_method(parent, "move_child", n, n.get_index())
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s:index" % ctx.rel(root, n)]}


func group(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var name: String = str(p.get("name", ""))
	var remove: bool = p.get("value", true) == false
	var path: String = ctx.rel(root, n)
	if remove != n.is_in_group(name):
		return ctx.err("%s is %s group %s." % [path, "not in" if remove else "already in", name])
	var ur: EditorUndoRedoManager = ctx.begin("%s group %s on %s" % ["remove" if remove else "add", name, path], root)
	if remove:
		ur.add_do_method(n, "remove_from_group", name)
		ur.add_undo_method(n, "add_to_group", name, true)
	else:
		ur.add_do_method(n, "add_to_group", name, true)
		ur.add_undo_method(n, "remove_from_group", name)
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s:groups" % path]}


func meta(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var name: String = str(p.get("name", ""))
	var path: String = ctx.rel(root, n)
	var had: bool = n.has_meta(name)
	var ur: EditorUndoRedoManager
	if p.has("value") and p.value == null:
		if not had:
			return ctx.err("%s has no metadata %s." % [path, name])
		ur = ctx.begin("remove meta %s from %s" % [name, path], root)
		ur.add_do_method(n, "remove_meta", name)
		ur.add_undo_method(n, "set_meta", name, n.get_meta(name))
	else:
		if not p.has("value"):
			return ctx.err("Pass value to set metadata, or value: null to remove it.")
		var parsed: Dictionary = ctx.parse(p.value)
		if parsed.has("_error"):
			return ctx.err(parsed._error)
		ur = ctx.begin("set meta %s on %s" % [name, path], root)
		ur.add_do_method(n, "set_meta", name, parsed.value)
		if had:
			ur.add_undo_method(n, "set_meta", name, n.get_meta(name))
		else:
			ur.add_undo_method(n, "remove_meta", name)
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s:metadata/%s" % [path, name]]}


func attach_script(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var path: String = ctx.rel(root, n)
	var before: Variant = n.get_script()
	var after: Script = null
	if p.has("value") and p.value == null:
		if before == null:
			return ctx.err("%s has no script." % path)
	else:
		if str(p.get("path", "")).is_empty():
			return ctx.err("Pass path to attach a script, or value: null to detach it.")
		var loaded: Variant = _load_script(str(p.path), n, path)
		if ctx.is_err(loaded):
			return loaded
		after = loaded
		if before == after:
			return ctx.err("%s already has %s." % [path, after.resource_path])
	var values: Dictionary = _script_values(n)
	# set_script() starts a fresh instance with defaults; values the new script declares the same
	# way (a subclass inherits them) are given back.
	var kept: Dictionary = {}
	if after != null:
		var declared: Dictionary = _declared(after)
		var old: Dictionary = _declared(before) if before is Script else {}
		for key: String in values:
			if declared.has(key) and old.has(key) and declared[key] == old[key]:
				kept[key] = values[key]
	var ur: EditorUndoRedoManager = ctx.begin("%s script on %s" % ["detach" if after == null else "attach", path], root)
	ur.add_do_method(self, "_restore_script", n, after, kept)
	ur.add_undo_method(self, "_restore_script", n, before, values)
	ctx.commit(root.scene_file_path)
	var out: Dictionary = {"changed": ["%s:script" % path]}
	if not kept.is_empty():
		out.kept = kept.keys()
	return out


func change_owner(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	if n == root:
		return ctx.err("The scene root has no owner.")
	var owner: Node = root if not p.has("value") else null
	if p.get("value") != null:
		var picked: Variant = ctx.node(root, str(p.value))
		if ctx.is_err(picked):
			return picked
		owner = picked
		if not owner.is_ancestor_of(n):
			return ctx.err("The owner must be an ancestor of %s." % ctx.rel(root, n))
	if owner == n.owner:
		return ctx.err("%s already has that owner." % ctx.rel(root, n))
	var ur: EditorUndoRedoManager = ctx.begin("set owner of %s" % ctx.rel(root, n), root)
	ur.add_do_method(n, "set_owner", owner)
	ur.add_undo_method(n, "set_owner", n.owner)
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s:owner" % ctx.rel(root, n)]}


func editable(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var path: String = ctx.rel(root, n)
	if n == root or n.scene_file_path.is_empty():
		return ctx.err(
			"%s is not an instanced scene; editable children apply to instances only." % path
		)
	var on: bool = bool(p.get("value", true))
	if root.is_editable_instance(n) == on:
		return ctx.err("Editable children of %s are already %s." % [path, "on" if on else "off"])
	var ur: EditorUndoRedoManager = ctx.begin("editable children %s on %s" % ["on" if on else "off", path], root)
	ur.add_do_method(root, "set_editable_instance", n, on)
	ur.add_undo_method(root, "set_editable_instance", n, not on)
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s:editable_children" % path]}


func unique(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var path: String = ctx.rel(root, n)
	var on: bool = bool(p.get("value", true))
	if n.unique_name_in_owner == on:
		return ctx.err("%s %s a unique name." % [path, "already has" if on else "does not have"])
	if on:
		var other: Node = root.get_node_or_null(NodePath("%" + String(n.name)))
		if other != null and other != n:
			return ctx.err(
				(
					"%s already uses the unique name %%%s; rename one of them first."
					% [ctx.rel(root, other), n.name]
				)
			)
	var ur: EditorUndoRedoManager = ctx.begin("unique name %s on %s" % ["on" if on else "off", path], root)
	ur.add_do_method(n, "set_unique_name_in_owner", on)
	ur.add_undo_method(n, "set_unique_name_in_owner", not on)
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s:unique_name_in_owner" % path]}


## Node.duplicate() copies live values, also what an animation preview left on the source. Gives
## the copy the RESET value of every property an AnimationPlayer of the scene animates under `n`;
## returns "path:property" of those with no RESET track, which keep the live value.
func _reset_animated(root: Node, n: Node, dup: Node) -> Array:
	var live: Array = []
	for player: Node in root.find_children("*", "AnimationPlayer", true, false):
		var anim_player: AnimationPlayer = player as AnimationPlayer
		var base: Node = anim_player.get_node_or_null(anim_player.root_node)
		if base == null:
			continue
		var reset: Animation = (
			anim_player.get_animation("RESET") if anim_player.has_animation("RESET") else null
		)
		for anim_name: String in anim_player.get_animation_list():
			var anim: Animation = anim_player.get_animation(anim_name)
			for t: int in anim.get_track_count():
				if not anim.track_get_type(t) in [Animation.TYPE_VALUE, Animation.TYPE_BEZIER]:
					continue
				var track: NodePath = anim.track_get_path(t)
				var target: Node = base.get_node_or_null(NodePath(str(track).get_slice(":", 0)))
				if target == null or not (target == n or n.is_ancestor_of(target)):
					continue
				var copy: Node = dup if target == n else dup.get_node_or_null(n.get_path_to(target))
				var prop: NodePath = NodePath(str(track.get_concatenated_subnames()))
				var label: String = "%s:%s" % [ctx.rel(root, target), prop]
				var r: int = reset.find_track(track, anim.track_get_type(t)) if reset != null else -1
				if copy == null or str(prop).is_empty():
					continue
				if r >= 0 and reset.track_get_key_count(r) > 0:
					var rest: Variant = (
						reset.bezier_track_get_key_value(r, 0)
						if anim.track_get_type(t) == Animation.TYPE_BEZIER
						else reset.track_get_key_value(r, 0)
					)
					copy.set_indexed(prop, rest)
				elif anim_name != "RESET" and not live.has(label):
					live.append(label)
	return live


## Checks that `n` can move under `new_parent`. Returns null or an error.
func _check_reparent(root: Node, n: Node, new_parent: Node) -> Variant:
	if n == root:
		return ctx.err("The scene root cannot be reparented.")
	if new_parent == n or n.is_ancestor_of(new_parent):
		return ctx.err("Cannot move %s under itself or its own child." % ctx.rel(root, n))
	if new_parent == n.get_parent():
		return ctx.err(
			(
				"%s is already a child of %s; use action move to change its order."
				% [ctx.rel(root, n), ctx.rel(root, new_parent)]
			)
		)
	if new_parent.has_node(NodePath(String(n.name))):
		return ctx.err(
			(
				"%s already has a child named %s; rename one of them first."
				% [ctx.rel(root, new_parent), n.name]
			)
		)
	return null


## Puts `n` under `parent` at `index` and gives `owned` back their owner. One undo step on
## purpose: batches merge into one action whose undo ops run in the order they were added.
func _attach(n: Node, parent: Node, index: int, owned: Array[Node], owner: Node) -> void:
	if n.get_parent() != null:
		n.get_parent().remove_child(n)
	parent.add_child(n, true)
	parent.move_child(n, index)
	for o: Node in owned:
		o.owner = owner


## The script at `file` if `n` (named `label` in messages) can carry it. Returns it or an error.
func _load_script(file: String, n: Node, label: String) -> Variant:
	file = ctx.normalize_path(file)
	if not ResourceLoader.exists(file):
		return ctx.err("Script %s does not exist; create it with godot_script first." % file)
	var start: int = McpScriptErrors.cursor()
	var loaded: Resource = load(file)
	if not loaded is Script:
		return ctx.err("%s is not a script." % file)
	var base: StringName = (loaded as Script).get_instance_base_type()
	if base.is_empty():
		return ctx.err(McpScriptErrors.invalid_base(file, start))
	if not n.is_class(base):
		return ctx.err("%s extends %s, but %s is a %s." % [file, base, label, n.get_class()])
	return loaded


## Puts `script` back on `n` with its property values. One undo step on purpose: batches merge into
## one action whose undo ops run in reverse order, and the values must follow the script.
func _restore_script(n: Node, script: Variant, values: Dictionary) -> void:
	n.set_script(script)
	for key: String in values:
		n.set(key, values[key])
