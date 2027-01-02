@tool
extends RefCounted
## Property helpers shared by the content editor modules (3D, physics, particles, shaders):
## compact reads of non-default values and undoable writes through "a:b:c" property paths.

const Value := preload("res://addons/godot_mcp/core/value.gd")
const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")

const PATH := "res://addons/godot_mcp/editor/content/props.gd"

const SKIP := [
	"script",
	"resource_name",
	"resource_local_to_scene",
	"resource_path",
	"resource_scene_unique_id",
]


## Non-default stored properties of `obj` as wire values. Built-in sub-resources are expanded to
## {"class": …, …} up to `depth` levels; saved resources stay preload("res://…").
static func compact(obj: Object, depth: int = 1) -> Dictionary:
	var out: Dictionary = {}
	if obj == null:
		return out
	var cls: String = obj.get_class()
	for info: Dictionary in obj.get_property_list():
		var name: String = info.name
		if (
			not (int(info.usage) & PROPERTY_USAGE_STORAGE)
			or SKIP.has(name)
			or name.contains("/") and obj is Node
		):
			continue
		var value: Variant = obj.get(name)
		if ClassDB.class_exists(cls) and _class_has_property(cls, name):
			var def: Variant = ClassDB.class_get_property_default_value(cls, name)
			if typeof(def) == typeof(value) and def == value:
				continue
			if value == null and def == null:
				continue
		elif value == null:
			continue
		out[name] = describe(value, depth)
	return out


## Wire value; built-in resources become {"class": …, non-default props} while depth lasts.
static func describe(value: Variant, depth: int = 1) -> Variant:
	if value is Resource and depth > 0:
		var res: Resource = value
		if res.resource_path.is_empty() or res.resource_path.contains("::"):
			var d: Dictionary = {"class": res.get_class()}
			d.merge(compact(res, depth - 1))
			return d
	if typeof(value) == TYPE_FLOAT:
		return tidy(value)
	return Value.to_json(value)


## Float stored in single precision, printed as written (0.9, not 0.8999999761581421).
static func tidy(v: float) -> Variant:
	if v == 0.0 or is_nan(v) or is_inf(v):
		return Value.to_json(v)
	var decimals: int = clampi(6 - int(floor(log(absf(v)) / log(10.0))), 0, 15)
	return String.num(v, decimals).to_float()


## Applies {"prop": value, "sub:prop": value} to `target` as one undo action.
## A class name for an object property ("BoxMesh") creates a new instance of it. Saved
## resources that get changed (and `container`, the file resource holding `target`) are written
## back to their files, on undo too, once the server has backed them up (ctx.check_saves).
## Returns {"changed": [...], "saved": [...]} or an error Dictionary.
static func apply(
	ctx: McpContext,
	target: Object,
	values: Dictionary,
	label: String,
	history: Object,
	file: String,
	container: Resource = null
) -> Variant:
	var steps: Variant = plan(ctx, target, values, label)
	if ctx.is_err(steps):
		return steps
	var saves: Array = []
	for s: Array in steps:
		if s[0] is Resource and is_file(s[0]) and not saves.has(s[0]):
			saves.append(s[0])
	if container != null and is_file(container) and not saves.has(container):
		saves.append(container)
	var paths: Array = saves.map(func(r: Resource) -> String: return r.resource_path)
	var refused: Dictionary = ctx.check_saves(paths)
	if not refused.is_empty():
		return refused
	var ur: EditorUndoRedoManager = begin(ctx, "%s set %s" % [label, ", ".join(values.keys())], history)
	var undo: Array = []
	for s: Array in steps:
		ur.add_do_property(s[0], s[1], s[2])
		undo.append([s[0], "set", [s[1], s[3]]])
		if s[2] is Resource:
			ur.add_do_reference(s[2])
	var save_calls: Array = saves.map(
		func(res: Resource) -> Array: return [ResourceSaver, "save", [res]]
	)
	if not saves.is_empty():
		ur.add_do_method(runner(), "run", save_calls)
	ur.add_undo_method(runner(), "run", undo + save_calls)
	ctx.commit(file)
	var out: Dictionary = {
		"changed": values.keys().map(func(key: Variant) -> String: return "%s:%s" % [label, key]),
	}
	if not saves.is_empty():
		out["saved"] = paths
	return out


## Sets values directly on an object that is not in the scene yet (no undo needed).
static func assign(ctx: McpContext, target: Object, values: Dictionary, label: String) -> Variant:
	if values.is_empty():
		return null
	var steps: Variant = plan(ctx, target, values, label)
	if ctx.is_err(steps):
		return steps
	for s: Array in steps:
		s[0].set(s[1], s[2])
	return null


## Resolves and parses every value. Returns [[object, property, new, old], …] or an error.
## New resources created on the way are filled in directly.
static func plan(ctx: McpContext, target: Object, values: Dictionary, label: String) -> Variant:
	if values.is_empty():
		return ctx.err('Pass values: {"property": value, "sub_resource:property": value}.')
	var steps: Array = []
	var created: Dictionary = {}  # "id:prop" -> new object assigned in this call
	for key: String in values:
		var path: PackedStringArray = str(key).split(":")
		var obj: Object = target
		for i: int in path.size() - 1:
			var outer: Dictionary = ctx.check_script(obj, path[i])
			if ctx.is_err(outer):
				return outer
			var hop: String = "%d:%s" % [obj.get_instance_id(), path[i]]
			var next: Variant = created.get(hop, obj.get(path[i]) if path[i] in obj else null)
			if typeof(next) != TYPE_OBJECT or next == null:
				var at: String = ":".join(path.slice(0, i + 1))
				return ctx.err(
					(
						'%s has no resource at "%s"; set it first, e.g. {"%s": "ClassName"}.'
						% [label, at, at]
					)
				)
			obj = next
		var prop: String = path[path.size() - 1]
		var checked: Dictionary = ctx.check_script(obj, prop)
		if ctx.is_err(checked):
			return checked
		if not prop in obj:
			return ctx.err(
				(
					'%s has no property "%s"; read it with the get action to see what it has.'
					% [obj.get_class(), prop]
				)
			)
		var parsed: Dictionary = _parse(ctx, obj, prop, values[key])
		if parsed.has("_error"):
			return ctx.err("%s: %s" % [key, parsed._error])
		var rejected: Dictionary = Common.check_export(ctx, obj, prop, parsed.value)
		if not rejected.is_empty():
			return rejected
		if parsed.get("new", false):
			created["%d:%s" % [obj.get_instance_id(), prop]] = parsed.value
		if created.values().has(obj):
			obj.set(prop, parsed.value)
		else:
			steps.append([obj, prop, parsed.value, obj.get(prop)])
	return steps


static func is_file(res: Resource) -> bool:
	return not res.resource_path.is_empty() and not res.resource_path.contains("::")


## Adds a new node of `cls` under params.parent as one undo action; `setup` configures it (and
## may add children) first. Returns the new Node or an error Dictionary.
static func add_node(
	ctx: McpContext, p: Dictionary, cls: String, setup: Callable = Callable()
) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var parent: Variant = ctx.node(root, str(p.get("parent", ".")))
	if ctx.is_err(parent):
		return parent
	if (
		not ClassDB.class_exists(cls)
		or not ClassDB.is_parent_class(cls, "Node")
		or not ClassDB.can_instantiate(cls)
	):
		return ctx.err(
			"Unknown node type %s; use a Godot node class name like MeshInstance3D." % cls
		)
	var n: Node = ClassDB.instantiate(cls)
	var wanted: String = str(p.get("name", ""))
	n.name = wanted if not wanted.is_empty() else cls
	if setup.is_valid():
		var failed: Variant = setup.call(n)
		if ctx.is_err(failed):
			n.free()
			return failed
	var ur: EditorUndoRedoManager = ctx.begin("add %s" % n.name, root)
	ur.add_do_method(parent, "add_child", n, true)
	ur.add_do_reference(n)
	var stack: Array[Node] = [n]
	while not stack.is_empty():
		var c: Node = stack.pop_back()
		ur.add_do_method(c, "set_owner", root)
		stack.append_array(c.get_children())
	ur.add_undo_method(parent, "remove_child", n)
	ctx.commit(root.scene_file_path)
	return n


## Runs [[object, method, args], …] in order. Undo/redo target for steps whose order matters:
## inside a batch Godot runs an action's undo operations last-first.
static func run(calls: Array) -> void:
	for c: Array in calls:
		(c[0] as Object).callv(c[1], c[2])


## ctx.begin() that keeps every operation in the context's history, so run() and ResourceSaver
## calls (objects with no history of their own) are not dropped as a history mismatch.
static func begin(ctx: McpContext, what: String, context: Object) -> EditorUndoRedoManager:
	var ur: EditorUndoRedoManager = ctx.begin(what, context)
	if context != null:
		ur.force_fixed_history()
	return ur


## The object to pass to add_do_method/add_undo_method for run().
static func runner() -> Object:
	return load(PATH)


static func _class_has_property(cls: String, name: String) -> bool:
	return ClassDB.class_get_property_list(cls).any(
		func(info: Dictionary) -> bool: return info.name == name
	)


static func _parse(ctx: McpContext, obj: Object, prop: String, raw: Variant) -> Dictionary:
	var info: Dictionary = Value.property_info(obj, prop)
	if not info.is_empty() and int(info.type) == TYPE_OBJECT and typeof(raw) == TYPE_STRING:
		var cls: String = str(raw)
		if ClassDB.class_exists(cls) and ClassDB.can_instantiate(cls):
			# Godot 4.8 lists the concrete mesh and shape choices before the base class. "-Class"
			# only hides a choice from the inspector.
			var bases: PackedStringArray = str(info.hint_string).split(",", false)
			var allowed: bool = bases.is_empty()
			for base: String in bases:
				if base.begins_with("-"):
					continue
				if not ClassDB.class_exists(base) or ClassDB.is_parent_class(cls, base):
					allowed = true
					break
			if not allowed:
				return {"_error": "Choose a compatible type for %s instead of %s." % [prop, cls]}
			return {"value": ClassDB.instantiate(cls), "new": true}
	return ctx.parse_for(obj, prop, raw)
