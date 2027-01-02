@tool
extends RefCounted
## ShaderMaterial uniforms and VisualShader graphs (live, undoable; file resources are saved).

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Props := preload("res://addons/godot_mcp/editor/content/props.gd")

const STAGES := [
	"vertex",
	"fragment",
	"light",
	"start",
	"process",
	"collide",
	"start_custom",
	"process_custom",
	"sky",
	"fog",
]

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"shader.uniforms": uniforms,
		"shader.set_uniform": set_uniform,
		"shader.vs_list": vs_list,
		"shader.vs_add": vs_add,
		"shader.vs_connect": vs_connect,
		"shader.vs_disconnect": vs_disconnect,
		"shader.vs_remove": vs_remove,
		"shader.vs_set": vs_set,
	}


func uniforms(p: Dictionary) -> Variant:
	var r: Variant = _material(p)
	if ctx.is_err(r):
		return r
	var mat: ShaderMaterial = r.res
	var list: Array = []
	for info: Dictionary in mat.shader.get_shader_uniform_list():
		if (
			int(info.usage)
			& (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP | PROPERTY_USAGE_CATEGORY)
		):
			continue
		var name: String = info.name
		var row: Dictionary = {"name": name, "type": type_string(int(info.type))}
		var value: Variant = mat.get_shader_parameter(name)
		var def: Variant = RenderingServer.shader_get_parameter_default(mat.shader.get_rid(), name)
		if def == null:
			def = _code_default(mat.shader, name, int(info.type))
		row["value"] = ctx.out(value if value != null else def)
		if value != null and def != null and value != def:
			row["default"] = ctx.out(def)
		list.append(row)
	var shader_path: String = mat.shader.resource_path
	return {
		"shader":
		shader_path if not shader_path.contains("::") else "<built-in %s>" % mat.shader.get_class(),
		"uniforms": list,
	}


func set_uniform(p: Dictionary) -> Variant:
	var r: Variant = _material(p)
	if ctx.is_err(r):
		return r
	var mat: ShaderMaterial = r.res
	var name: String = str(p.get("name", ""))
	var type: int = -1
	for info: Dictionary in mat.shader.get_shader_uniform_list():
		if info.name == name:
			type = int(info.type)
	if type == -1:
		return ctx.err('The shader has no uniform "%s"; list them with the uniforms action.' % name)
	var parsed: Dictionary = ctx.parse(p.get("value"), type)
	if parsed.has("_error"):
		return ctx.err("%s: %s" % [name, parsed._error])
	var refused: Dictionary = _check_save(mat)
	if not refused.is_empty():
		return refused
	var root: Node = r.root
	var ur: EditorUndoRedoManager = Props.begin(ctx, "uniform %s %s" % [r.label, name], root if root != null else mat)
	var saved: String = _record(
		ur,
		mat,
		[[mat, "set_shader_parameter", [name, parsed.value]]],
		[[mat, "set_shader_parameter", [name, mat.get_shader_parameter(name)]]]
	)
	ctx.commit(root.scene_file_path if root != null else mat.resource_path)
	var out: Dictionary = {"changed": ["%s:%s" % [r.label, name]]}
	if not saved.is_empty():
		out["saved"] = [saved]
	return out


func vs_list(p: Dictionary) -> Variant:
	var r: Variant = _visual(p)
	if ctx.is_err(r):
		return r
	var vs: VisualShader = r.vs
	var nodes: Array = []
	for id: int in vs.get_node_list(r.stage):
		var n: VisualShaderNode = vs.get_node(r.stage, id)
		var row: Dictionary = {
			"id": id, "class": n.get_class(), "position": ctx.out(vs.get_node_position(r.stage, id)),
		}
		row.merge(Props.compact(n, 0))
		row.erase("output_port_for_preview")
		row.erase("linked_parent_graph_frame")
		nodes.append(row)
	var links: Array = vs.get_node_connections(r.stage).map(
		func(c: Dictionary) -> Array: return [c.from_node, c.from_port, c.to_node, c.to_port]
	)
	return {
		"mode": ["spatial", "canvas_item", "particles", "sky", "fog"][vs.get_mode()],
		"nodes": nodes,
		"connections": links,
	}


func vs_add(p: Dictionary) -> Variant:
	var r: Variant = _visual(p, true)
	if ctx.is_err(r):
		return r
	var cls: String = str(p.get("type", ""))
	if (
		not ClassDB.class_exists(cls)
		or not ClassDB.is_parent_class(cls, "VisualShaderNode")
		or not ClassDB.can_instantiate(cls)
	):
		return ctx.err(
			(
				"type must be a VisualShaderNode class like VisualShaderNodeColorConstant"
				+ " or VisualShaderNodeTexture."
			)
		)
	var n: VisualShaderNode = ClassDB.instantiate(cls)
	var failed: Variant = Props.assign(ctx, n, p.get("values", {}), cls)
	if ctx.is_err(failed):
		return failed
	var vs: VisualShader = r.vs
	var pos: Vector2 = Vector2.ZERO
	if p.has("position"):
		var parsed: Dictionary = ctx.parse(p.position, TYPE_VECTOR2)
		if parsed.has("_error"):
			return ctx.err("position: %s" % parsed._error)
		pos = parsed.value
	var id: int = vs.get_valid_node_id(r.stage)
	var ur: EditorUndoRedoManager = _begin(r, "add %s to" % cls)
	ur.add_do_reference(n)
	var out: Dictionary = _commit(
		r, ur, [[vs, "add_node", [r.stage, n, pos, id]]], [[vs, "remove_node", [r.stage, id]]]
	)
	out["id"] = id
	return out


func vs_connect(p: Dictionary) -> Variant:
	var r: Variant = _link(p)
	if ctx.is_err(r):
		return r
	var vs: VisualShader = r.vs
	var l: Array = r.link
	if not vs.can_connect_nodes(r.stage, l[0], l[1], l[2], l[3]):
		return ctx.err(
			"Cannot connect %d:%d to %d:%d; check the port numbers and that it makes no loop." % l
		)
	var ur: EditorUndoRedoManager = _begin(r, "connect in")
	var do_calls: Array = []
	var undo_calls: Array = [[vs, "disconnect_nodes", [r.stage, l[0], l[1], l[2], l[3]]]]
	# An input takes one connection: the new one replaces the old.
	for c: Dictionary in vs.get_node_connections(r.stage):
		if c.to_node == l[2] and c.to_port == l[3]:
			do_calls.append(
				[vs, "disconnect_nodes", [r.stage, c.from_node, c.from_port, c.to_node, c.to_port]]
			)
			undo_calls.append(
				[vs, "connect_nodes", [r.stage, c.from_node, c.from_port, c.to_node, c.to_port]]
			)
	do_calls.append([vs, "connect_nodes", [r.stage, l[0], l[1], l[2], l[3]]])
	var out: Dictionary = _commit(r, ur, do_calls, undo_calls)
	out["connected"] = l
	return out


func vs_disconnect(p: Dictionary) -> Variant:
	var r: Variant = _link(p)
	if ctx.is_err(r):
		return r
	var vs: VisualShader = r.vs
	var l: Array = r.link
	if not vs.is_node_connection(r.stage, l[0], l[1], l[2], l[3]):
		return ctx.err("%d:%d is not connected to %d:%d." % l)
	var ur: EditorUndoRedoManager = _begin(r, "disconnect in")
	var out: Dictionary = _commit(
		r,
		ur,
		[[vs, "disconnect_nodes", [r.stage, l[0], l[1], l[2], l[3]]]],
		[[vs, "connect_nodes", [r.stage, l[0], l[1], l[2], l[3]]]]
	)
	out["disconnected"] = l
	return out


func vs_remove(p: Dictionary) -> Variant:
	var r: Variant = _visual(p, true)
	if ctx.is_err(r):
		return r
	var vs: VisualShader = r.vs
	var id: int = int(p.get("id", -1))
	if id < 2 or not vs.get_node_list(r.stage).has(id):
		return ctx.err(
			"No removable node %d in the %s stage (0 is the output node)." % [id, STAGES[r.stage]]
		)
	var n: VisualShaderNode = vs.get_node(r.stage, id)
	var ur: EditorUndoRedoManager = _begin(r, "remove node %d from" % id)
	ur.add_undo_reference(n)
	var undo_calls: Array = [[vs, "add_node", [r.stage, n, vs.get_node_position(r.stage, id), id]]]
	for c: Dictionary in vs.get_node_connections(r.stage):
		if c.from_node == id or c.to_node == id:
			undo_calls.append(
				[vs, "connect_nodes", [r.stage, c.from_node, c.from_port, c.to_node, c.to_port]]
			)
	var out: Dictionary = _commit(r, ur, [[vs, "remove_node", [r.stage, id]]], undo_calls)
	out["removed"] = id
	return out


func vs_set(p: Dictionary) -> Variant:
	var r: Variant = _visual(p)
	if ctx.is_err(r):
		return r
	var vs: VisualShader = r.vs
	var id: int = int(p.get("id", -1))
	if not vs.get_node_list(r.stage).has(id):
		return ctx.err("No node %d in the %s stage; list ids with vs_list." % [id, STAGES[r.stage]])
	var root: Node = r.root
	var history: Object = root if root != null else vs
	return Props.apply(
		ctx,
		vs.get_node(r.stage, id),
		p.get("values", {}),
		"%s#%d" % [r.label, id],
		history,
		root.scene_file_path if root != null else vs.resource_path,
		vs
	)


## The resource to edit: params.path (a material or shader file) or the `property` (default
## "material") of params.node. Returns {res, root (or null), label} or an error.
func _resource(p: Dictionary) -> Variant:
	if p.has("path"):
		var path: String = ctx.normalize_path(str(p.path))
		if not ResourceLoader.exists(path):
			return ctx.err("Resource %s does not exist." % path)
		return {"res": load(path), "root": null, "label": path}
	if not p.has("node"):
		return ctx.err("Pass path (a .tres material or shader) or node (with scene).")
	return _node_resource(p)


func _node_resource(p: Dictionary) -> Variant:
	var t: Array = ctx.target(p)
	if ctx.is_err(t[0]):
		return t[0]
	var prop: String = str(p.get("property", "material"))
	if not prop in t[1]:
		return ctx.err(
			'%s has no property %s; pass property: "material_override" or similar.' % [p.node, prop]
		)
	var res: Variant = t[1].get(prop)
	if res == null:
		return ctx.err("%s has no %s; assign a ShaderMaterial first." % [p.node, prop])
	return {"res": res, "root": t[0], "label": "%s:%s" % [ctx.rel(t[0], t[1]), prop]}


func _material(p: Dictionary) -> Variant:
	var r: Variant = _resource(p)
	if ctx.is_err(r):
		return r
	if not r.res is ShaderMaterial:
		return ctx.err("%s is a %s, not a ShaderMaterial." % [r.label, r.res.get_class()])
	if (r.res as ShaderMaterial).shader == null:
		return ctx.err("%s has no shader." % r.label)
	return r


## Default written in the shader source (the headless renderer does not report defaults).
func _code_default(shader: Shader, name: String, type: int) -> Variant:
	var re: RegEx = RegEx.create_from_string("uniform\\s+\\w+\\s+" + name + "\\b[^=;]*=\\s*([^;]+);")
	var m: RegExMatch = re.search(shader.code)
	if m == null:
		return null
	var text: String = m.get_string(1).strip_edges()
	for glsl: Array in [["ivec", "Vector%di"], ["vec", "Vector%d"]]:
		var vm: RegExMatch = RegEx.create_from_string("^" + glsl[0] + "([234])\\(").search(text)
		if vm != null:
			var n: int = int(vm.get_string(1))
			var ctor: String = "Color" if type == TYPE_COLOR else glsl[1] % n
			text = ctor + text.substr(vm.get_end() - 1)
			break
	var parsed: Dictionary = ctx.parse(text, type)
	return null if parsed.has("_error") else parsed.value


## {} if _record may save `res`: it is no file, or the server backed it up (ctx.check_saves).
func _check_save(res: Resource) -> Dictionary:
	return ctx.check_saves([res.resource_path] if Props.is_file(res) else [])


## Adds the do and undo steps as one ordered call each, saving `res` after both if it is a file.
func _record(
	ur: EditorUndoRedoManager, res: Resource, do_calls: Array, undo_calls: Array
) -> String:
	var save: Array = [[ResourceSaver, "save", [res]]] if Props.is_file(res) else []
	ur.add_do_method(Props.runner(), "run", do_calls + save)
	ur.add_undo_method(Props.runner(), "run", undo_calls + save)
	return res.resource_path if not save.is_empty() else ""


## {vs, stage, root, label} for a VisualShader in a file, a material file or a node's material.
## `editing`: the caller will save the shader through _record.
func _visual(p: Dictionary, editing: bool = false) -> Variant:
	var r: Variant = _resource(p)
	if ctx.is_err(r):
		return r
	var vs: Variant = r.res
	if vs is ShaderMaterial:
		vs = (vs as ShaderMaterial).shader
	if not vs is VisualShader:
		return ctx.err("%s is not a VisualShader (or a material using one)." % r.label)
	var stage: int = STAGES.find(str(p.get("stage", "fragment")))
	if stage == -1:
		return ctx.err("stage must be one of %s." % ", ".join(STAGES))
	r["vs"] = vs
	r["stage"] = stage
	if editing:
		var refused: Dictionary = _check_save(vs)
		if not refused.is_empty():
			return refused
	return r


func _commit(
	r: Dictionary, ur: EditorUndoRedoManager, do_calls: Array, undo_calls: Array
) -> Dictionary:
	var saved: String = _record(ur, r.vs, do_calls, undo_calls)
	var root: Node = r.root
	ctx.commit(root.scene_file_path if root != null else (r.vs as Resource).resource_path)
	return {"saved": [saved]} if not saved.is_empty() else {}


func _begin(r: Dictionary, what: String) -> EditorUndoRedoManager:
	var root: Node = r.root
	return Props.begin(ctx, "%s %s" % [what, r.label], root if root != null else r.vs)


func _link(p: Dictionary) -> Variant:
	var r: Variant = _visual(p, true)
	if ctx.is_err(r):
		return r
	var vs: VisualShader = r.vs
	var from: int = int(p.get("from", -1))
	var to: int = int(p.get("to", -1))
	var a: VisualShaderNode = (
		vs.get_node(r.stage, from) if vs.get_node_list(r.stage).has(from) else null
	)
	var b: VisualShaderNode = (
		vs.get_node(r.stage, to) if vs.get_node_list(r.stage).has(to) else null
	)
	if a == null or b == null:
		return ctx.err(
			(
				"No node %d in the %s stage; list ids with vs_list."
				% [from if a == null else to, STAGES[r.stage]]
			)
		)
	r["link"] = [from, int(p.get("from_port", 0)), to, int(p.get("to_port", 0))]
	return r
