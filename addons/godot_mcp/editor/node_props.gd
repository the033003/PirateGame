@tool
extends RefCounted
## Node properties: get, set (typed values, enum names, resources, sub-properties like
## "position:x"), reset to the default, and the list of overridable properties with defaults.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const SceneOps := preload("res://addons/godot_mcp/editor/scene.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")
const TMP_DIR := "res://.godot/mcp/tmp"

const SKIP_USAGE := PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP
const MAX_HINT := 120

var ctx: McpContext


## res:// path of the scene `root` inherits from, or "".
static func inherited_base(root: Node) -> String:
	var own: String = root.scene_file_path
	if own.is_empty() or not ResourceLoader.exists(own):
		return ""
	var packed: Variant = load(own)
	if not packed is PackedScene:
		return ""
	var state: SceneState = (packed as PackedScene).get_state()
	if state.get_node_count() == 0:
		return ""
	var base: PackedScene = state.get_node_instance(0)
	return base.resource_path if base != null else ""


## True if a typed array holds nodes (a Node class or a script extending one).
static func _is_node_class(like: Array) -> bool:
	var script: Variant = like.get_typed_script()
	if script is Script:
		return ClassDB.is_parent_class((script as Script).get_instance_base_type(), "Node")
	var cls: StringName = like.get_typed_class_name()
	return ClassDB.class_exists(cls) and (cls == "Node" or ClassDB.is_parent_class(cls, "Node"))


## True if `obj` is the class `cls`, built-in or class_name.
static func _is_a(obj: Object, cls: String) -> bool:
	return obj.is_class(cls) or SceneOps.script_is(obj, cls)


static func _same(a: Variant, b: Variant) -> bool:
	if a == null and b == null:
		return true
	if typeof(a) != typeof(b):
		return false
	if typeof(a) == TYPE_FLOAT and is_nan(a) and is_nan(b):
		return true
	return a == b


func methods() -> Dictionary:
	return {
		"node.get": get_props,
		"node.set": set_prop,
		"node.reset": reset_prop,
		"node.props": list_props,
		"node.set_many": set_many,
		"node.set_many_file": set_many_file,
	}


func get_props(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var prop: String = str(p.get("property", ""))
	if not prop.is_empty():
		var info: Dictionary = _info(root, n, prop, false)
		if ctx.is_err(info):
			return info
		return {"value": ctx.out(n.get_indexed(NodePath(prop)))}
	ctx.check_script(n)
	var cache: Dictionary = {}
	var props: Dictionary = {}
	for info: Dictionary in n.get_property_list():
		if (
			not info.usage & PROPERTY_USAGE_STORAGE
			or info.usage & SKIP_USAGE
			or info.name == "script"
		):
			continue
		var value: Variant = n.get(info.name)
		var fallback: Variant = default_value(root, n, info.name, cache)
		if fallback is Dictionary and fallback.has("_none") or not _same(value, fallback):
			props[info.name] = ctx.out(value)
	_free_cache(cache)
	var out: Dictionary = {"type": n.get_class(), "props": props}
	if n.get_script() != null:
		out.script = (n.get_script() as Script).resource_path
	if not n.scene_file_path.is_empty() and n != root:
		out.instance = n.scene_file_path
	return out


func set_prop(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var prop: String = str(p.get("property", ""))
	var info: Dictionary = _info(root, n, prop)
	if ctx.is_err(info):
		return info
	if info.usage & PROPERTY_USAGE_READ_ONLY:
		return ctx.err("%s is read-only." % prop)
	var parsed: Dictionary = _parse(root, n, prop, info, p.get("value"))
	if parsed.has("_error"):
		return ctx.err(parsed._error)
	if (
		prop == "anchors_preset"
		and n is Control
		and int(n.get("layout_mode")) != 1
		and not n.get_parent() is Container
	):
		return _apply_preset(root, n, parsed.value)
	return _apply(root, n, prop, parsed.value, "set")


func reset_prop(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	var prop: String = str(p.get("property", ""))
	if prop.contains(":"):
		return ctx.err(
			'Reset a whole property ("%s"), not a sub-property.' % prop.get_slice(":", 0)
		)
	var info: Dictionary = _info(root, n, prop)
	if ctx.is_err(info):
		return info
	var cache: Dictionary = {}
	var fallback: Variant = default_value(root, n, prop, cache)
	_free_cache(cache)
	if fallback is Dictionary and fallback.has("_none"):
		return ctx.err("%s has no known default; set it with action set instead." % prop)
	return _apply(root, n, prop, fallback, "reset")


## One property on every node of a scene matching the filters, live, as one undo step.
func set_many(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var plan: Variant = _plan(root, p)
	if ctx.is_err(plan):
		return plan
	var count: int = plan.edits.size()
	if count > 0 and not bool(p.get("dry_run", false)):
		var kept: Dictionary = _check_kept(root, str(p.property), plan.edits)
		if ctx.is_err(kept):
			return kept
		var ur: EditorUndoRedoManager = ctx.begin("set %s on %d nodes" % [p.property, count], root)
		for edit: Array in plan.edits:
			ur.add_do_method(edit[0], "set_indexed", NodePath(str(p.property)), edit[1])
			ur.add_undo_method(
				edit[0],
				"set_indexed",
				NodePath(str(p.property)),
				(edit[0] as Node).get_indexed(NodePath(str(p.property)))
			)
		ctx.commit((root as Node).scene_file_path)
	return _summary(plan)


## The same on a scene file that is not open: loads it, sets, and packs it into a temporary
## file that the server copies over the original (so the write gets a backup).
func set_many_file(p: Dictionary) -> Variant:
	var path: String = ctx.normalize_path(str(p.get("scene", "")))
	var packed: Variant = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if not packed is PackedScene:
		return ctx.err("%s is not a loadable scene." % path)
	var root: Node = (packed as PackedScene).instantiate(PackedScene.GEN_EDIT_STATE_MAIN)
	if root == null:
		return ctx.err("%s failed to instantiate; open it in the editor to see the error." % path)
	var plan: Dictionary = _plan(root, p)
	var out: Dictionary = plan if ctx.is_err(plan) else _edit_scene_copy(root, path, p, plan)
	root.free()
	return out


func _edit_scene_copy(root: Node, path: String, p: Dictionary, plan: Dictionary) -> Dictionary:
	var out: Dictionary = _summary(plan)
	if plan.edits.is_empty():
		return out
	var binary: bool = path.get_extension().to_lower() == "scn"
	var uid: int = ResourceLoader.get_resource_uid(path) if binary else ResourceUID.INVALID_ID
	if uid != ResourceUID.INVALID_ID and not ResourceSaver.has_method("set_uid"):
		return ctx.err("Open %s in the editor to preserve its UID on this Godot version." % path)
	if bool(p.get("dry_run", false)):
		return out
	var kept: Dictionary = _check_kept(root, str(p.property), plan.edits)
	if ctx.is_err(kept):
		return kept
	for edit: Array in plan.edits:
		(edit[0] as Node).set_indexed(NodePath(str(p.property)), edit[1])
	var result: PackedScene = PackedScene.new()
	var error: Error = result.pack(root)
	if error != OK:
		return ctx.err("Could not pack %s (%s)." % [path, error_string(error)])

	DirAccess.make_dir_recursive_absolute(TMP_DIR)
	var tmp: String = "%s/set_many_%d" % [TMP_DIR, Time.get_ticks_usec()]
	if binary:
		# Older servers read every temporary file as UTF-8.
		if not p.has("compressed"):
			return ctx.err("Update the MCP server before editing closed binary scenes.")
		tmp += ".scn"
		var flags: int = ResourceSaver.FLAG_COMPRESS if p.compressed else 0
		error = ResourceSaver.save(result, tmp, flags)
		if error == OK and uid != ResourceUID.INVALID_ID:
			error = ResourceSaver.call("set_uid", tmp, uid)
	else:
		tmp += ".tscn"
		error = _save_text_copy(result, path, tmp)
	if error != OK:
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(tmp)
		return ctx.err("Could not write %s (%s)." % [path, error_string(error)])
	out.file = ProjectSettings.globalize_path(tmp)
	return out


## Godot keys external resource IDs by scene path. Give the temporary save the
## original IDs so changing one property doesn't renumber every reference.
func _save_text_copy(scene: PackedScene, path: String, tmp: String) -> Error:
	var resources: Array[Resource] = []
	# Dependencies are paths or uid://…::type::fallback_path.
	for dependency: String in ResourceLoader.get_dependencies(path):
		var source: String = ctx.normalize_path(dependency.get_slice("::", 0))
		if source.begins_with("uid://"):
			source = dependency.get_slice("::", 2)
		var resource: Resource = ResourceLoader.get_cached_ref(source)
		if resource != null:
			resource.set_id_for_path(tmp, resource.get_id_for_path(path))
			resources.append(resource)
	var error: Error = ResourceSaver.save(scene, tmp)
	for resource: Resource in resources:
		resource.set_id_for_path(tmp, "")
	return error


func list_props(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var root: Node = t[0]
	var n: Node = t[1]
	ctx.check_script(n)
	var pattern: String = str(p.get("name", ""))
	var limit: int = int(p.get("limit", 40))
	var offset: int = int(p.get("offset", 0))
	var cache: Dictionary = {}
	var rows: Array = []
	var total: int = 0
	for info: Dictionary in n.get_property_list():
		if not info.usage & PROPERTY_USAGE_EDITOR or info.usage & SKIP_USAGE:
			continue
		var name: String = str(info.name)
		if not pattern.is_empty() and not (name.matchn(pattern) or name.containsn(pattern)):
			continue
		total += 1
		if total <= offset or rows.size() >= limit:
			continue
		var value: Variant = n.get(name)
		var row: Dictionary = {"name": name, "type": _type_text(info), "value": ctx.out(value)}
		var fallback: Variant = default_value(root, n, name, cache)
		if not (fallback is Dictionary and fallback.has("_none")) and not _same(value, fallback):
			row.default = ctx.out(fallback)
		rows.append(row)
	_free_cache(cache)
	var out: Dictionary = {"total": total, "props": rows}
	if offset + rows.size() < total:
		out.next_offset = offset + rows.size()
	return out


## Value `prop` has when not overridden: from the instanced or inherited scene the node comes
## from, else the script default, else the class default. {"_none": true} when unknown.
## `cache` holds instantiated base scenes; free it with _free_cache.
func default_value(root: Node, n: Node, prop: String, cache: Dictionary) -> Variant:
	var base: Node = _base_equivalent(root, n, cache)
	if base != null:
		return base.get(prop)
	var script: Variant = n.get_script()
	if script is Script:
		for info: Dictionary in (script as Script).get_script_property_list():
			if info.name == prop:
				return (script as Script).get_property_default_value(prop)
	var cls: String = n.get_class()
	for info: Dictionary in ClassDB.class_get_property_list(cls):
		if info.name == prop:
			return ClassDB.class_get_property_default_value(cls, prop)
	return {"_none": true}


## Property info for "prop" or "prop:sub", or an error Dictionary with a "did you mean". A script
## that cannot reload blocks an edit. A read still gets the value the editor has.
func _info(root: Node, n: Node, prop: String, editing: bool = true) -> Dictionary:
	if editing and n != root:
		var owner: Node = SceneOps.edit_owner(root, n)
		if owner == null:
			return ctx.err("Assign an owner to %s before editing its properties." % ctx.rel(root, n))
		if owner != root:
			return ctx.err(
				'Enable godot_node editable on "%s" or edit %s directly to save this change.'
				% [ctx.rel(root, owner), owner.scene_file_path]
			)
	var base: String = prop.get_slice(":", 0)
	var checked: Dictionary = ctx.check_script(n, base)
	var info: Dictionary = Value.property_info(n, base)
	if ctx.is_err(checked) and (editing or info.is_empty()):
		return checked
	if not info.is_empty():
		return info
	var best: String = ""
	var best_score: float = 0.0
	for item: Dictionary in n.get_property_list():
		var score: float = String(item.name).similarity(base)
		if score > best_score:
			best_score = score
			best = item.name
	var hint: String = (
		' Did you mean "%s"?' % best if best_score > 0.5 else " List them with action props."
	)
	return ctx.err(
		'%s (%s) has no property "%s".%s' % [ctx.rel(root, n), n.get_class(), base, hint]
	)


## An anchors preset only takes effect in the Anchors layout mode; like the editor's anchor menu,
## it switches the control to that mode. Undo puts the mode, anchors and offsets back.
func _apply_preset(root: Node, n: Control, preset: Variant) -> Variant:
	var label: String = ctx.rel(root, n)
	var before: Dictionary = {"layout_mode": n.get("layout_mode")}
	for side: String in ["left", "top", "right", "bottom"]:
		before["anchor_" + side] = n.get("anchor_" + side)
		before["offset_" + side] = n.get("offset_" + side)
	var ur: EditorUndoRedoManager = ctx.begin("set %s:anchors_preset" % label, root)
	ur.add_do_method(self, "_set_all", n, {"layout_mode": 1, "anchors_preset": preset})
	ur.add_undo_method(self, "_set_all", n, before)
	ctx.commit(root.scene_file_path)
	var out: Dictionary = {"changed": ["%s:layout_mode" % label, "%s:anchors_preset" % label]}
	if n.get("anchors_preset") != preset:
		out.value = ctx.out(n.get("anchors_preset"))
	return out


## Sets several properties in order; one undo step, so a batch cannot reorder them.
func _set_all(n: Object, values: Dictionary) -> void:
	for key: String in values:
		n.set(key, values[key])


## {edits: [[node, value]], matched, skipped: [paths without the property or with bad values]}.
func _plan(root: Node, p: Dictionary) -> Dictionary:
	var filters: Array = ["type", "name", "group", "script"]
	if not filters.any(func(k: String) -> bool: return not str(p.get(k, "")).is_empty()):
		return ctx.err("Pass at least one filter: type, name, group or script.")
	var prop: String = str(p.get("property", ""))
	var base: String = prop.get_slice(":", 0)
	var edits: Array = []
	var matched: int = 0
	var skipped: Array = []
	for n: Node in SceneOps.select(root, root, p):
		var checked: Dictionary = ctx.check_script(n, base)
		var info: Dictionary = Value.property_info(n, base)
		if ctx.is_err(checked):
			if not info.is_empty():
				return checked
			skipped.append("%s: %s" % [ctx.rel(root, n), checked._error])
		if info.is_empty():
			continue
		matched += 1
		var parsed: Dictionary = _parse(root, n, prop, info, p.get("value"))
		if parsed.has("_error"):
			skipped.append("%s: %s" % [ctx.rel(root, n), parsed._error])
			continue
		if not _same(n.get_indexed(NodePath(prop)), parsed.value):
			var rejected: Dictionary = Common.check_export(ctx, n, prop, parsed.value)
			if not rejected.is_empty():
				return rejected
			edits.append([n, parsed.value])
	var paths: Array = []
	for edit: Array in edits:
		paths.append(ctx.rel(root, edit[0]))
	return {"edits": edits, "matched": matched, "skipped": skipped, "paths": paths}


func _check_kept(root: Node, prop: String, edits: Array) -> Dictionary:
	for edit: Array in edits:
		var label: String = "%s:%s" % [ctx.rel(root, edit[0]), prop]
		var kept: Dictionary = Common.check_kept(ctx, edit[0], prop, label)
		if ctx.is_err(kept):
			return kept
	return {}


func _summary(plan: Dictionary) -> Dictionary:
	var out: Dictionary = {"matched": plan.matched, "changed": plan.edits.size()}
	if not plan.paths.is_empty():
		out.nodes = plan.paths.slice(0, 20)
	if not plan.skipped.is_empty():
		out.skipped = plan.skipped.slice(0, 5)
	return out


func _apply(root: Node, n: Node, prop: String, value: Variant, verb: String) -> Variant:
	var path: NodePath = NodePath(prop)
	var label: String = "%s:%s" % [ctx.rel(root, n), prop]
	var old: Variant = n.get_indexed(path)
	if _same(old, value):
		return {"changed": []}
	var rejected: Dictionary = Common.check_export(ctx, n, prop, value)
	if not rejected.is_empty():
		return rejected
	var kept: Dictionary = _check_kept(root, prop, [[n, value]])
	if ctx.is_err(kept):
		return kept
	# Methods rather than properties: property ops resolve paths against the action context,
	# which breaks when the same batch also adds or removes nodes.
	var ur: EditorUndoRedoManager = ctx.begin("%s %s" % [verb, label], root)
	ur.add_do_method(n, "set_indexed", path, value)
	ur.add_undo_method(n, "set_indexed", path, old)
	ctx.commit(root.scene_file_path)
	var out: Dictionary = {"changed": [label]}
	var actual: Variant = n.get_indexed(path)
	if not _same(actual, value):
		out.value = ctx.out(actual)
	return out


func _parse(root: Node, n: Node, prop: String, info: Dictionary, raw: Variant) -> Dictionary:
	if prop.contains(":"):
		var current: Variant = n.get_indexed(NodePath(prop))
		return ctx.parse(raw, typeof(current))
	if (
		info.type == TYPE_OBJECT
		and info.hint == PROPERTY_HINT_NODE_TYPE
		and typeof(raw) == TYPE_STRING
	):
		var target: Variant = _node_ref(root, n, raw)
		if ctx.is_err(target):
			return target
		var wanted_class: String = str(info.hint_string)
		if not wanted_class.is_empty() and not _is_a(target, wanted_class):
			return {
				"_error":
				(
					"%s needs a %s, got %s (%s)."
					% [prop, wanted_class, ctx.rel(root, target), (target as Node).get_class()]
				),
			}
		return {"value": target}
	var current: Variant = n.get(prop)
	if (
		info.type == TYPE_ARRAY
		and typeof(current) == TYPE_ARRAY
		and (current as Array).get_typed_builtin() == TYPE_OBJECT
		and _is_node_class(current)
	):
		return _node_array(root, n, raw, current)
	return _parse_value(n, prop, info, raw)


## Common.value_for, with an Object checked against the property's resource type.
func _parse_value(n: Node, prop: String, info: Dictionary, raw: Variant) -> Dictionary:
	var parsed: Dictionary = Common.value_for(ctx, n, prop, raw)
	if (
		parsed.has("_error")
		and not parsed.has("_resource")
		and info.type == TYPE_OBJECT
		and info.hint == PROPERTY_HINT_RESOURCE_TYPE
	):
		var first: String = str(info.hint_string).get_slice(",", 0)
		var example: String = first if ClassDB.can_instantiate(first) else "ClassName"
		return {
			"_error":
			(
				'%s For a new %s write "%s.new()" or {"type": "%s", …properties}.'
				% [parsed._error, str(info.hint_string).replace(",", " or "), example, example]
			),
		}
	if parsed.has("_error") or info.type != TYPE_OBJECT or parsed.value == null:
		return parsed
	var wanted: String = str(info.hint_string)
	if info.hint == PROPERTY_HINT_RESOURCE_TYPE and not wanted.is_empty():
		var fits: Callable = func(cls: String) -> bool: return _is_a(parsed.value, cls.strip_edges())
		if not Array(wanted.split(",")).any(fits):
			return {
				"_error":
				"%s needs a %s, got a %s." % [prop, wanted, (parsed.value as Object).get_class()],
			}
	return parsed


## Node a reference text names. Plain paths ("UI/Score") and the "<Label:UI/Score>" form `get`
## returns are relative to the scene root; NodePath("../X") and ^"../X" are relative to `n`, as
## the .tscn stores them. Returns the Node or an error.
func _node_ref(root: Node, n: Node, raw: Variant) -> Variant:
	if raw is Node:
		return raw
	if typeof(raw) == TYPE_NODE_PATH:
		return _node_from(root, n, raw)
	var text: String = str(raw).strip_edges()
	if text.begins_with("<") and text.ends_with(">") and text.contains(":"):
		return ctx.node(root, text.substr(text.find(":") + 1).trim_suffix(">"))
	if text.begins_with('^"') or text.begins_with("NodePath("):
		return _node_from(root, n, NodePath(Value.unwrap_text(text)))
	return ctx.node(root, Value.unwrap_text(text))


func _node_from(root: Node, n: Node, path: NodePath) -> Variant:
	var found: Node = n.get_node_or_null(path)
	if found == null or not (found == root or root.is_ancestor_of(found)):
		return ctx.err(
			(
				(
					"%s has no node at %s (paths in NodePath(…) are relative to the node;"
					+ " plain paths to the scene root)."
				)
				% [ctx.rel(root, n), str(path)]
			)
		)
	return found


## A typed array of nodes (Array[Label], Array[MyClass]) from a JSON list or a literal list of
## node references (see _node_ref), each checked against the element type.
func _node_array(root: Node, n: Node, raw: Variant, like: Array) -> Dictionary:
	var items: Variant = raw
	if typeof(raw) == TYPE_STRING:
		var parsed: Dictionary = Value.parse_literal(str(raw))
		if parsed.has("_error") or typeof(parsed.value) != TYPE_ARRAY:
			return {
				"_error":
				(
					'Expected a list of node paths like ["UI/Score", "UI/Lives"], got %s.'
					% JSON.stringify(raw)
				),
			}
		items = parsed.value
	if typeof(items) != TYPE_ARRAY:
		return {
			"_error":
			(
				'Expected a list of node paths like ["UI/Score", "UI/Lives"], got %s.'
				% Value.to_text(raw)
			),
		}
	var nodes: Array = []
	for item: Variant in items:
		var target: Variant = _node_ref(root, n, item)
		if ctx.is_err(target):
			return target
		nodes.append(target)
	return Value.typed_array(nodes, like)


func _type_text(info: Dictionary) -> String:
	var text: String = type_string(info.type)
	if info.type == TYPE_OBJECT and not str(info.hint_string).is_empty():
		text = str(info.hint_string)
	elif (
		info.hint in [PROPERTY_HINT_ENUM, PROPERTY_HINT_FLAGS]
		and not str(info.hint_string).is_empty()
	):
		text = (
			"%s %s(%s)"
			% [text, "enum" if info.hint == PROPERTY_HINT_ENUM else "flags", info.hint_string]
		)
	if text.length() > MAX_HINT:
		text = text.substr(0, MAX_HINT) + "…"
	return text


## The node matching `n` in a fresh instance of the scene `n` was instanced or inherited from.
func _base_equivalent(root: Node, n: Node, cache: Dictionary) -> Node:
	var instance: Node = null
	var base_path: String = ""
	if n != root and not n.scene_file_path.is_empty():
		instance = n
		base_path = n.scene_file_path
	elif n.owner != null and n.owner != root and not n.owner.scene_file_path.is_empty():
		instance = n.owner
		base_path = n.owner.scene_file_path
	else:
		instance = root
		base_path = inherited_base(root)
	if base_path.is_empty() or not ResourceLoader.exists(base_path):
		return null
	if not cache.has(base_path):
		var packed: Variant = load(base_path)
		cache[base_path] = (packed as PackedScene).instantiate() if packed is PackedScene else null
	var base: Node = cache[base_path]
	if base == null:
		return null
	return base.get_node_or_null(instance.get_path_to(n))


func _free_cache(cache: Dictionary) -> void:
	for key: String in cache:
		if cache[key] != null:
			(cache[key] as Node).free()
