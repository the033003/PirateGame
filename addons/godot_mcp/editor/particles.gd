@tool
extends RefCounted
## GPU/CPU particles (2D/3D): compact read, set (node or process material), add, convert, preview.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Props := preload("res://addons/godot_mcp/editor/content/props.gd")

const TYPES := ["GPUParticles2D", "GPUParticles3D", "CPUParticles2D", "CPUParticles3D"]
const OTHER := {
	"GPUParticles2D": "CPUParticles2D",
	"CPUParticles2D": "GPUParticles2D",
	"GPUParticles3D": "CPUParticles3D",
	"CPUParticles3D": "GPUParticles3D",
}

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"particles.get": get_props,
		"particles.set": set_props,
		"particles.add": add,
		"particles.convert": convert,
		"particles.restart": restart,
		"particles.preview": preview,
	}


func get_props(p: Dictionary) -> Variant:
	var t: Variant = _particles(p)
	if ctx.is_err(t):
		return t
	var out: Dictionary = {"class": t[1].get_class(), "emitting": t[1].emitting}
	out.merge(Props.compact(t[1], 2))
	return out


## Keys the node lacks go to its process material, so {"gravity": …} works on GPU particles.
func set_props(p: Dictionary) -> Variant:
	var t: Variant = _particles(p)
	if ctx.is_err(t):
		return t
	var n: Node = t[1]
	var values: Dictionary = _route(n, p.get("values", {}))
	if (
		"process_material" in n
		and n.get("process_material") == null
		and not values.has("process_material")
	):
		for key: String in values:
			if str(key).begins_with("process_material:"):
				var message: String = (
					'%s has no process material; pass {"process_material": "ParticleProcessMaterial"} too.'
					% p.get("node", "")
				)
				return ctx.err(message)
	return Props.apply(ctx, n, values, ctx.rel(t[0], n), t[0], t[0].scene_file_path)


## Adds particles ready to emit: GPU gets a ParticleProcessMaterial, 3D gets a quad mesh.
func add(p: Dictionary) -> Variant:
	var cls: String = str(p.get("type", "GPUParticles2D"))
	if not TYPES.has(cls):
		return ctx.err("type must be one of %s." % ", ".join(TYPES))
	var values: Dictionary = p.get("values", {})
	var setup: Callable = func(n: Node) -> Variant:
		if cls.begins_with("GPU"):
			n.set("process_material", ParticleProcessMaterial.new())
		if cls == "GPUParticles3D":
			n.set("draw_pass_1", QuadMesh.new())
		elif cls == "CPUParticles3D":
			n.set("mesh", QuadMesh.new())
		return Props.assign(ctx, n, _route(n, values), cls)
	var n: Variant = Props.add_node(ctx, p, cls, setup)
	if ctx.is_err(n):
		return n
	return {"added": ctx.rel(EditorInterface.get_edited_scene_root(), n)}


## Replaces CPU particles with GPU ones or the reverse (same name, place and transform).
func convert(p: Dictionary) -> Variant:
	var t: Variant = _particles(p)
	if ctx.is_err(t):
		return t
	var root: Node = t[0]
	var old: Node = t[1]
	if old == root:
		return ctx.err("Cannot convert the scene root; wrap the particles in a parent node first.")
	if old.get_child_count() > 0:
		return ctx.err("%s has children; move them out before converting." % ctx.rel(root, old))
	if (
		old.get_class().begins_with("GPU")
		and not old.get("process_material") is ParticleProcessMaterial
	):
		return ctx.err(
			"Only GPU particles with a ParticleProcessMaterial can become CPU particles."
		)
	var cls: String = OTHER[old.get_class()]
	var made: Node = ClassDB.instantiate(cls)
	made.call("convert_from_particles", old)
	made.name = old.name
	made.set("transform", old.get("transform"))
	made.set("visible", old.get("visible"))
	if cls.begins_with("GPU") and made.get("process_material") == null:
		made.set("process_material", ParticleProcessMaterial.new())
	var parent: Node = old.get_parent()
	var index: int = old.get_index()
	var ur: EditorUndoRedoManager = Props.begin(ctx, "convert %s to %s" % [ctx.rel(root, old), cls], root)
	ur.add_do_method(Props.runner(), "run", _swap(parent, old, made, index, root))
	ur.add_undo_method(Props.runner(), "run", _swap(parent, made, old, index, root))
	ur.add_do_reference(made)
	ur.add_undo_reference(old)
	ctx.commit(root.scene_file_path)
	return {"changed": ["%s:class" % ctx.rel(root, made)], "class": cls}


## Restarts emission now (editor preview; nothing is saved).
func restart(p: Dictionary) -> Variant:
	var t: Variant = _particles(p)
	if ctx.is_err(t):
		return t
	t[1].call("restart")
	return {"restarted": ctx.rel(t[0], t[1]), "emitting": t[1].emitting}


## Turns emission on or off in the editor (the emitting property, undoable).
func preview(p: Dictionary) -> Variant:
	var t: Variant = _particles(p)
	if ctx.is_err(t):
		return t
	var on: bool = bool(p.get("value", true))
	var result: Variant = Props.apply(
		ctx, t[1], {"emitting": on}, ctx.rel(t[0], t[1]), t[0], t[0].scene_file_path
	)
	if not ctx.is_err(result) and on:
		t[1].call("restart")
	return result


func _particles(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	if not TYPES.has(t[1].get_class()):
		return ctx.err("%s is a %s, not GPU/CPU particles." % [p.get("node", ""), t[1].get_class()])
	return t


func _route(n: Node, given: Dictionary) -> Dictionary:
	var values: Dictionary = {}
	for key: String in given:
		var head: String = str(key).split(":")[0]
		var routed: Variant = (
			("process_material:" + str(key)) if not head in n and "process_material" in n else key
		)
		values[routed] = given[key]
	return values


func _swap(parent: Node, out: Node, into: Node, index: int, root: Node) -> Array:
	return [
		[parent, "remove_child", [out]],
		[parent, "add_child", [into, true]],
		[parent, "move_child", [into, index]],
		[into, "set_owner", [root]],
	]
