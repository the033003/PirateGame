@tool
extends RefCounted
## Physics bodies, collision shapes, collision layers/masks by name, navigation node properties.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Props := preload("res://addons/godot_mcp/editor/content/props.gd")

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"physics.get": get_props,
		"physics.set": set_props,
		"physics.body": add_body,
		"physics.shape": shape,
		"physics.layers": layers,
		"physics.set_layers": set_layers,
	}


func get_props(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var n: Node = t[1]
	var out: Dictionary = {"class": n.get_class()}
	out.merge(Props.compact(n, 2))
	var shapes: Array = []
	for c: Node in n.get_children():
		if (
			c is CollisionShape2D
			or c is CollisionShape3D
			or c is CollisionPolygon2D
			or c is CollisionPolygon3D
		):
			shapes.append(
				{
					"node": ctx.rel(t[0], c),
					"shape": Props.describe(c.get("shape"), 1) if "shape" in c else c.get("polygon"),
				}
			)
	if not shapes.is_empty():
		out["shapes"] = shapes
	return out


func set_props(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	return Props.apply(
		ctx, t[1], p.get("values", {}), ctx.rel(t[0], t[1]), t[0], t[0].scene_file_path
	)


## A body (StaticBody2D, RigidBody3D, Area2D, …) with a CollisionShape child holding `shape`.
func add_body(p: Dictionary) -> Variant:
	var cls: String = str(p.get("type", ""))
	if (
		not ClassDB.is_parent_class(cls, "CollisionObject2D")
		and not ClassDB.is_parent_class(cls, "CollisionObject3D")
	):
		return ctx.err(
			"type must be a body or area class like StaticBody2D, CharacterBody3D or Area2D."
		)
	var is_3d: bool = ClassDB.is_parent_class(cls, "CollisionObject3D")
	var shape_cls: String = str(p.get("shape", "BoxShape3D" if is_3d else "RectangleShape2D"))
	if (
		not ClassDB.is_parent_class(shape_cls, "Shape3D" if is_3d else "Shape2D")
		or not ClassDB.can_instantiate(shape_cls)
	):
		return ctx.err(
			(
				"shape must be a %s class like %s."
				% ["Shape3D" if is_3d else "Shape2D", "BoxShape3D" if is_3d else "CircleShape2D"]
			)
		)
	var values: Dictionary = p.get("values", {})
	var setup: Callable = func(body: Node) -> Variant:
		var cs: Node = CollisionShape3D.new() if is_3d else CollisionShape2D.new()
		cs.name = "Shape"
		var s: Resource = ClassDB.instantiate(shape_cls)
		for key: String in values:
			if not str(key) in s:
				cs.free()
				return ctx.err('%s has no property "%s".' % [shape_cls, key])
			var parsed: Dictionary = ctx.parse_for(s, str(key), values[key])
			if parsed.has("_error"):
				cs.free()
				return ctx.err("%s: %s" % [key, parsed._error])
			s.set(str(key), parsed.value)
		cs.set("shape", s)
		body.add_child(cs)
		return null
	var n: Variant = Props.add_node(ctx, p, cls, setup)
	if ctx.is_err(n):
		return n
	var root: Node = EditorInterface.get_edited_scene_root()
	return {"added": [ctx.rel(root, n), ctx.rel(root, n) + "/Shape"]}


## Reads or replaces/resizes the shape of a CollisionShape (or of a body's first one).
func shape(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var n: Node = t[1]
	if not (n is CollisionShape2D or n is CollisionShape3D):
		for c: Node in n.get_children():
			if c is CollisionShape2D or c is CollisionShape3D:
				n = c
				break
	if not (n is CollisionShape2D or n is CollisionShape3D):
		var message: String = (
			"%s is not a CollisionShape2D/3D and has none as a child; add one with the body action."
			% p.get("node", "")
		)
		return ctx.err(message)
	var type: String = str(p.get("type", ""))
	var values: Dictionary = p.get("values", {})
	if type.is_empty() and values.is_empty():
		return {"node": ctx.rel(t[0], n), "shape": Props.describe(n.get("shape"), 1)}
	var all: Dictionary = {}
	if not type.is_empty():
		all["shape"] = type
	for key: String in values:
		all["shape:" + str(key)] = values[key]
	return Props.apply(ctx, n, all, ctx.rel(t[0], n), t[0], t[0].scene_file_path)


## Layer and mask of every collision object and navigation node in the scene, by layer name.
func layers(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var rows: Array = []
	var used: Dictionary = {}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_front()
		stack.append_array(n.get_children())
		var kind: String = _kind(n)
		if kind.is_empty():
			continue
		used[kind] = true
		var row: Dictionary = {"node": ctx.rel(root, n), "class": n.get_class()}
		if kind.ends_with("navigation"):
			row["navigation"] = _names(int(n.get("navigation_layers")), kind)
		else:
			row["layer"] = _names(int(n.get("collision_layer")), kind)
			row["mask"] = _names(int(n.get("collision_mask")), kind)
		rows.append(row)
	var names: Dictionary = {}
	for kind: String in used:
		var named: Dictionary = {}
		for i: int in range(1, 33):
			var label: String = str(ProjectSettings.get_setting("layer_names/%s/layer_%d" % [kind, i], ""))
			if not label.is_empty():
				named[str(i)] = label
		names[kind] = named
	return {"objects": rows, "names": names}


## Sets collision layer/mask (or navigation layers) from layer names or 1-based numbers.
func set_layers(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var n: Node = t[1]
	var kind: String = _kind(n)
	if kind.is_empty():
		return ctx.err("%s is not a collision object or navigation node." % p.get("node", ""))
	var parsed: Variant = _layer_values(p, kind)
	if ctx.is_err(parsed):
		return parsed
	var values: Dictionary = parsed
	var result: Variant = Props.apply(ctx, n, values, ctx.rel(t[0], n), t[0], t[0].scene_file_path)
	if ctx.is_err(result):
		return result
	var out: Dictionary = {"changed": result.changed}
	for prop: String in values:
		out[prop] = _names(values[prop], kind)
	return out


## The layer properties to set from params.layer and params.mask, as {property: bits}, or an error.
func _layer_values(p: Dictionary, kind: String) -> Variant:
	var values: Dictionary = {}
	for key: String in ["layer", "mask"]:
		if not p.has(key):
			continue
		var bits: Variant = _bits(p[key], kind)
		if ctx.is_err(bits):
			return bits
		var prop: String = (
			"navigation_layers" if kind.ends_with("navigation") else "collision_" + str(key)
		)
		if kind.ends_with("navigation") and key == "mask":
			return ctx.err("Navigation nodes have only navigation layers; pass layer.")
		values[prop] = bits
	if values.is_empty():
		return ctx.err("Pass layer and/or mask as lists of layer names or numbers (1-32).")
	return values


func _kind(n: Node) -> String:
	if n is CollisionObject2D:
		return "2d_physics"
	if n is CollisionObject3D:
		return "3d_physics"
	if "navigation_layers" in n:
		return (
			"3d_navigation"
			if n is Node3D or n is NavigationAgent3D or n.get_class().ends_with("3D")
			else "2d_navigation"
		)
	return ""


func _names(bits: int, kind: String) -> Array:
	var out: Array = []
	for i: int in range(1, 33):
		if bits & (1 << (i - 1)):
			var label: String = str(ProjectSettings.get_setting("layer_names/%s/layer_%d" % [kind, i], ""))
			out.append(label if not label.is_empty() else i)
	return out


func _bits(list: Variant, kind: String) -> Variant:
	if typeof(list) != TYPE_ARRAY:
		return ctx.err('Layers are a list like ["player", 3].')
	var bits: int = 0
	for item: Variant in list:
		var index: int = -1
		if typeof(item) in [TYPE_INT, TYPE_FLOAT]:
			index = int(item)
		else:
			for i: int in range(1, 33):
				if (
					str(ProjectSettings.get_setting("layer_names/%s/layer_%d" % [kind, i], ""))
					== str(item)
				):
					index = i
		if index < 1 or index > 32:
			var message: String = (
				'No %s layer named "%s"; name layers in Project Settings > Layer Names or use numbers 1-32.'
				% [kind, item]
			)
			return ctx.err(message)
		bits |= 1 << (index - 1)
	return bits
