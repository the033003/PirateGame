@tool
extends RefCounted
## Blend points of AnimationNodeBlendSpace1D/2D graphs, for editor/animtree.gd: blend spaces have
## no add_node, only add_blend_point. Every edit is one undo step. The two classes share no base
## with these methods, so the graph is a Variant.


## Blend points as {index, animation (or type), position}.
static func read(ctx: Object, bs: Variant) -> Array:
	var out: Array = []
	for i: int in bs.get_blend_point_count():
		var node: AnimationRootNode = bs.get_blend_point_node(i)
		var point: Dictionary = {"index": i}
		if node is AnimationNodeAnimation:
			point.animation = str(node.animation)
		else:
			point.type = node.get_class().trim_prefix("AnimationNode")
		point.position = ctx.out(bs.get_blend_point_position(i))
		out.append(point)
	return out


## Adds a blend point at `position` (a number on a BlendSpace1D, a Vector2 on a BlendSpace2D).
static func add(ctx: Object, g: Dictionary, p: Dictionary, made: AnimationRootNode) -> Variant:
	var bs: Variant = g.graph
	var one_axis: bool = bs is AnimationNodeBlendSpace1D
	if not p.has("position"):
		return ctx.err(
			"Pass position: %s." % ("a number on the axis" if one_axis else "Vector2(x, y)")
		)
	var parsed: Dictionary = ctx.parse(p.position, TYPE_FLOAT if one_axis else TYPE_VECTOR2)
	if ctx.is_err(parsed):
		return parsed
	var animation: String = str(p.get("animation", p.get("name", "")))
	if made is AnimationNodeAnimation:
		if animation.is_empty():
			return ctx.err("Pass animation: the animation this blend point plays.")
		made.animation = StringName(animation)
	var index: int = bs.get_blend_point_count()
	var label: String = (
		animation if made is AnimationNodeAnimation else made.get_class().trim_prefix("AnimationNode")
	)
	var ur: EditorUndoRedoManager = ctx.begin("add blend point %s" % label, g.tree)
	ur.add_do_method(bs, "add_blend_point", made, parsed.value, index)
	ur.add_undo_method(bs, "remove_blend_point", index)
	ur.add_do_reference(made)
	ctx.commit(g.file)
	return {"added": label, "index": index}


## Removes the blend point playing animation `name`, or the one at index `name`.
static func remove(ctx: Object, g: Dictionary, name: String) -> Variant:
	var bs: Variant = g.graph
	var index: int = int(name) if name.is_valid_int() else -1
	for i: int in bs.get_blend_point_count():
		var node: AnimationRootNode = bs.get_blend_point_node(i)
		if index < 0 and node is AnimationNodeAnimation and str(node.animation) == name:
			index = i
	if index < 0 or index >= bs.get_blend_point_count():
		return ctx.err(
			'No blend point "%s"; pass its animation or index (see action "read").' % name
		)
	var point: AnimationRootNode = bs.get_blend_point_node(index)
	var ur: EditorUndoRedoManager = ctx.begin("remove blend point %d" % index, g.tree)
	ur.add_do_method(bs, "remove_blend_point", index)
	ur.add_undo_method(bs, "add_blend_point", point, bs.get_blend_point_position(index), index)
	ur.add_undo_reference(point)
	ctx.commit(g.file)
	return {"removed": index}
