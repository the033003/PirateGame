@tool
extends RefCounted
## AnimationTree graphs: state machines (states, transitions) and blend trees (nodes, connections),
## plus tree parameters. Every edit is one undo step.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")
const McpBlendPoints := preload("res://addons/godot_mcp/editor/content/blend_points.gd")

const SWITCH := ["immediate", "sync", "at_end"]
const ADVANCE := ["disabled", "enabled", "auto"]

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"animtree.read": read,
		"animtree.root": set_root,
		"animtree.add": add,
		"animtree.remove": remove,
		"animtree.connect": connect_nodes,
		"animtree.disconnect": disconnect_nodes,
		"animtree.params": params,
		"animtree.set_param": set_param,
	}


func read(p: Dictionary) -> Variant:
	var g: Variant = _graph(p)
	if ctx.is_err(g):
		return g
	var graph: AnimationRootNode = g.graph
	var out: Dictionary = {"type": _short(graph)}
	if graph is AnimationNodeStateMachine:
		var sm: AnimationNodeStateMachine = graph
		var states: Dictionary = {}
		for name: String in _names(sm, "states"):
			if name in ["Start", "End"]:
				continue
			states[name] = _summary(sm.get_node(name), sm.get_node_position(name))
		out.states = states
		var transitions: Array = []
		for i: int in sm.get_transition_count():
			transitions.append(_transition(sm, i))
		out.transitions = transitions
	elif graph is AnimationNodeBlendTree:
		var bt: AnimationNodeBlendTree = graph
		var nodes: Dictionary = {}
		for name: String in _names(bt, "nodes"):
			if name == "output":
				continue
			nodes[name] = _summary(bt.get_node(name), bt.get_node_position(name))
		out.nodes = nodes
		out.connections = _connections(bt)
	elif _is_blend_space(graph):
		out.points = McpBlendPoints.read(ctx, graph)
	else:
		out.properties = Common.props(ctx, graph)
	return out


func set_root(p: Dictionary) -> Variant:
	if p.has("path"):
		return ctx.err(
			'A file is its own root; create the file with godot_resource create {type: "AnimationNodeBlendSpace1D"}.'
		)
	var tree: Variant = _tree(p)
	if ctx.is_err(tree):
		return tree
	var made: Variant = _new_node(str(p.get("type", "StateMachine")))
	if ctx.is_err(made):
		return made
	if not made is AnimationRootNode:
		return ctx.err(
			"The tree root must be a StateMachine, BlendTree, BlendSpace1D/2D or Animation."
		)
	var ur: EditorUndoRedoManager = ctx.begin("set AnimationTree root", tree)
	ur.add_do_property(tree, "tree_root", made)
	ur.add_undo_property(tree, "tree_root", tree.tree_root)
	ctx.commit(ctx.current_scene_path())
	return {"changed": ["%s:tree_root" % p.node], "type": _short(made)}


func add(p: Dictionary) -> Variant:
	var g: Variant = _graph(p)
	if ctx.is_err(g):
		return g
	var graph: AnimationRootNode = g.graph
	if _is_blend_space(graph):
		var point: Variant = _new_node(str(p.get("type", "Animation")))
		if ctx.is_err(point):
			return point
		if not point is AnimationRootNode:
			return ctx.err("A blend point plays an Animation, BlendSpace, BlendTree or StateMachine.")
		return McpBlendPoints.add(ctx, g, p, point)
	var name: String = str(p.get("name", ""))
	var bad: Variant = _check_new_node(graph, name)
	if ctx.is_err(bad):
		return bad
	var made: Variant = _new_node(str(p.get("type", "Animation")))
	if ctx.is_err(made):
		return made
	if p.has("animation"):
		if not made is AnimationNodeAnimation:
			return ctx.err("animation applies only to type Animation.")
		made.animation = StringName(str(p.animation))
	var pos: Vector2 = Vector2(
		(
			100
			+ (
				160
				* _names(graph, "states" if graph is AnimationNodeStateMachine else "nodes").size()
			)
		),
		100
	)
	if p.has("position"):
		var parsed: Dictionary = ctx.parse(p.position, TYPE_VECTOR2)
		if ctx.is_err(parsed):
			return parsed
		pos = parsed.value
	var ur: EditorUndoRedoManager = ctx.begin("add %s to AnimationTree" % name, g.tree)
	ur.add_do_method(graph, "add_node", name, made, pos)
	ur.add_undo_method(graph, "remove_node", name)
	ur.add_do_reference(made)
	ctx.commit(g.file)
	return {"added": name, "type": _short(made)}


func remove(p: Dictionary) -> Variant:
	var g: Variant = _graph(p)
	if ctx.is_err(g):
		return g
	var graph: AnimationRootNode = g.graph
	if _is_blend_space(graph):
		return McpBlendPoints.remove(ctx, g, str(p.get("name", "")))
	var name: String = str(p.get("name", ""))
	if (
		not (graph is AnimationNodeStateMachine or graph is AnimationNodeBlendTree)
		or not graph.has_node(name)
		or name in ["Start", "End", "output"]
	):
		return ctx.err('No removable node "%s" in this graph; see action "read".' % name)
	var node: AnimationNode = graph.get_node(name)
	var ur: EditorUndoRedoManager = ctx.begin("remove %s from AnimationTree" % name, g.tree)
	ur.add_do_method(graph, "remove_node", name)
	var links: Array = []
	if graph is AnimationNodeStateMachine:
		var sm: AnimationNodeStateMachine = graph
		for i: int in sm.get_transition_count():
			var from: String = str(sm.get_transition_from(i))
			var to: String = str(sm.get_transition_to(i))
			if from == name or to == name:
				links.append([from, to, sm.get_transition(i)])
	else:
		for c: Dictionary in _connections(graph):
			if c.to == name or c.from == name:
				links.append([c.to, c.port, c.from])
	ur.add_undo_method(
		self, "_restore_node", graph, name, node, graph.get_node_position(name), links
	)
	ur.add_undo_reference(node)
	ctx.commit(g.file)
	return {"removed": name}


## State machine: add or update the transition from → to. Blend tree: connect from's output to
## input `port` of to.
func connect_nodes(p: Dictionary) -> Variant:
	var g: Variant = _graph(p)
	if ctx.is_err(g):
		return g
	var graph: AnimationRootNode = g.graph
	var from: String = str(p.get("from", ""))
	var to: String = str(p.get("to", ""))
	for n: String in [from, to]:
		if not graph.has_method("has_node") or not graph.has_node(n):
			return ctx.err('No node "%s" in this graph; see action "read".' % n)
	if graph is AnimationNodeStateMachine:
		return _connect_states(g, graph, from, to, p)
	var bt: AnimationNodeBlendTree = graph
	var port: int = int(p.get("port", 0))
	var target: AnimationNode = bt.get_node(to)
	if port < 0 or port >= target.get_input_count():
		return ctx.err(
			(
				"%s has %d inputs; pass port: 0..%d."
				% [to, target.get_input_count(), target.get_input_count() - 1]
			)
		)
	if from == to or from == "output":
		return ctx.err(
			"Connect a node's output to another node's input: from is the source, to the receiver."
		)
	var ur: EditorUndoRedoManager = ctx.begin("connect %s to %s:%d" % [from, to, port], g.tree)
	ur.add_do_method(bt, "connect_node", to, port, from)
	ur.add_undo_method(bt, "disconnect_node", to, port)
	for c: Dictionary in _connections(bt):
		if c.to == to and c.port == port:
			ur.add_undo_method(bt, "connect_node", to, port, c.from)
	ctx.commit(g.file)
	return {"connected": "%s -> %s:%d" % [from, to, port]}


func disconnect_nodes(p: Dictionary) -> Variant:
	var g: Variant = _graph(p)
	if ctx.is_err(g):
		return g
	var graph: AnimationRootNode = g.graph
	var to: String = str(p.get("to", ""))
	if graph is AnimationNodeStateMachine:
		var sm: AnimationNodeStateMachine = graph
		var from: String = str(p.get("from", ""))
		for i: int in sm.get_transition_count():
			if str(sm.get_transition_from(i)) == from and str(sm.get_transition_to(i)) == to:
				var ur: EditorUndoRedoManager = ctx.begin("remove transition %s -> %s" % [from, to], g.tree)
				ur.add_do_method(sm, "remove_transition", from, to)
				ur.add_undo_method(sm, "add_transition", from, to, sm.get_transition(i))
				ctx.commit(g.file)
				return {"disconnected": "%s -> %s" % [from, to]}
		return ctx.err('No transition %s -> %s; see action "read".' % [from, to])
	if not graph is AnimationNodeBlendTree:
		return ctx.err("disconnect works on a StateMachine or BlendTree.")
	var port: int = int(p.get("port", 0))
	for c: Dictionary in _connections(graph):
		if c.to == to and c.port == port:
			var ur: EditorUndoRedoManager = ctx.begin("disconnect %s:%d" % [to, port], g.tree)
			ur.add_do_method(graph, "disconnect_node", to, port)
			ur.add_undo_method(graph, "connect_node", to, port, c.from)
			ctx.commit(g.file)
			return {"disconnected": "%s -> %s:%d" % [c.from, to, port]}
	return ctx.err("Input %d of %s is not connected." % [port, to])


func params(p: Dictionary) -> Variant:
	var tree: Variant = _tree(p)
	if ctx.is_err(tree):
		return tree
	var out: Dictionary = {}
	for info: Dictionary in tree.get_property_list():
		var name: String = str(info.name)
		if name.begins_with("parameters/") and int(info.usage) & PROPERTY_USAGE_EDITOR:
			out[name.trim_prefix("parameters/")] = ctx.out(tree.get(name))
	return out


func set_param(p: Dictionary) -> Variant:
	var tree: Variant = _tree(p)
	if ctx.is_err(tree):
		return tree
	var prop: String = str(p.get("property", ""))
	if not prop.begins_with("parameters/"):
		prop = "parameters/" + prop
	if not Common.has_property(tree, prop):
		return ctx.err(
			(
				'AnimationTree has no parameter "%s"; list them with action "params".'
				% prop.trim_prefix("parameters/")
			)
		)
	var parsed: Dictionary = ctx.parse_for(tree, prop, p.get("value"))
	if ctx.is_err(parsed):
		return parsed
	var ur: EditorUndoRedoManager = ctx.begin("set %s" % prop, tree)
	ur.add_do_property(tree, prop, parsed.value)
	ur.add_undo_property(tree, prop, tree.get(prop))
	ctx.commit(ctx.current_scene_path())
	return {"changed": ["%s:%s" % [p.node, prop]], "saved": false}


## Checks that `graph` takes child nodes and has no node called `name`. Returns null or an error.
func _check_new_node(graph: AnimationRootNode, name: String) -> Variant:
	if not (graph is AnimationNodeStateMachine or graph is AnimationNodeBlendTree):
		return ctx.err(
			"Nodes can be added only to a StateMachine or BlendTree; pass parent: the path of one."
		)
	if name.is_empty():
		return ctx.err("Pass name: the new state or node name.")
	if graph.has_node(name):
		return ctx.err(
			'"%s" already exists in this graph; remove it first or pick another name.' % name
		)
	return null


## Re-adds a removed node with its transitions or connections (one call, so order is fixed).
func _restore_node(
	graph: AnimationRootNode, name: String, node: AnimationNode, pos: Vector2, links: Array
) -> void:
	graph.add_node(name, node, pos)
	for link: Array in links:
		if graph is AnimationNodeStateMachine:
			graph.add_transition(link[0], link[1], link[2])
		else:
			graph.connect_node(link[0], link[1], link[2])


func _connect_states(
	g: Dictionary, sm: AnimationNodeStateMachine, from: String, to: String, p: Dictionary
) -> Variant:
	var exists: bool = sm.has_transition(from, to)
	var tr: AnimationNodeStateMachineTransition = null
	if exists:
		for i: int in sm.get_transition_count():
			if str(sm.get_transition_from(i)) == from and str(sm.get_transition_to(i)) == to:
				tr = sm.get_transition(i)
	else:
		tr = AnimationNodeStateMachineTransition.new()
	var values: Dictionary = {}
	if p.has("switch"):
		values.switch_mode = Common.enum_value(SWITCH, p.switch)
		if values.switch_mode < 0:
			return ctx.err("switch must be one of %s." % ", ".join(SWITCH))
	if p.has("advance"):
		values.advance_mode = Common.enum_value(ADVANCE, p.advance)
		if values.advance_mode < 0:
			return ctx.err("advance must be one of %s." % ", ".join(ADVANCE))
	if p.has("condition"):
		values.advance_condition = StringName(str(p.condition))
	if p.has("expression"):
		values.advance_expression = str(p.expression)
	if p.has("xfade"):
		values.xfade_time = float(p.xfade)
	var ur: EditorUndoRedoManager = ctx.begin("transition %s -> %s" % [from, to], g.tree)
	if exists:
		Common.add_props(ur, tr, values)
	else:
		for key: String in values:
			tr.set(key, values[key])
		ur.add_do_method(sm, "add_transition", from, to, tr)
		ur.add_undo_method(sm, "remove_transition", from, to)
		ur.add_do_reference(tr)
	ctx.commit(g.file)
	return {"changed" if exists else "connected": "%s -> %s" % [from, to]}


func _tree(p: Dictionary) -> Variant:
	if p.has("path"):
		return ctx.err("Parameters belong to a running AnimationTree; pass node, not path.")
	if not p.has("node"):
		return ctx.err("Pass node: the AnimationTree, or path: a .tres holding an AnimationTree root.")
	var n: Variant = ctx.target_node(p)
	if ctx.is_err(n):
		return n
	if not n is AnimationTree:
		return ctx.err("%s is a %s, not an AnimationTree." % [p.get("node", ""), n.get_class()])
	return n


## The graph at `parent` ("" is the root; "Move/Blend" descends by node names) of the tree
## `node` or the resource file `path`: {tree (undo history), graph, file}.
func _graph(p: Dictionary) -> Variant:
	var graph: AnimationNode = null
	var holder: Object = null
	var file: String = ctx.current_scene_path()
	if p.has("path"):
		if p.has("node"):
			return ctx.err("Pass node (an AnimationTree) or path (a .tres), not both.")
		var t: Variant = Common.target(ctx, {"path": p.path})
		if ctx.is_err(t):
			return t
		if not t.res is AnimationRootNode:
			return ctx.err(
				(
					"%s holds a %s, not a StateMachine, BlendTree or BlendSpace1D/2D."
					% [t.label, t.res.get_class()]
				)
			)
		graph = t.res
		holder = t.res
		file = t.label
	else:
		var tree: Variant = _tree(p)
		if ctx.is_err(tree):
			return tree
		graph = tree.tree_root
		if graph == null:
			return ctx.err('%s has no tree_root; set one with action "root".' % p.node)
		holder = tree
	var path: String = str(p.get("parent", ""))
	for part: String in path.split("/", false):
		if not graph.has_method("has_node") or not graph.has_node(part):
			return ctx.err('No node "%s" under %s; see action "read".' % [part, path])
		graph = graph.get_node(part)
	return {"tree": holder, "graph": graph, "file": file}


func _is_blend_space(graph: Object) -> bool:
	return graph is AnimationNodeBlendSpace1D or graph is AnimationNodeBlendSpace2D


## Node names from storage properties ("states/<name>/node"), which also works on Godot 4.4.
func _names(graph: Object, prefix: String) -> Array:
	var out: Array = []
	for info: Dictionary in graph.get_property_list():
		var name: String = str(info.name)
		if name.begins_with(prefix + "/") and name.ends_with("/node"):
			out.append(name.get_slice("/", 1))
	return out


func _summary(node: AnimationNode, pos: Vector2) -> Dictionary:
	var out: Dictionary = {"type": _short(node), "position": ctx.out(pos)}
	if node is AnimationNodeAnimation:
		out.animation = str(node.animation)
	return out


func _transition(sm: AnimationNodeStateMachine, i: int) -> Dictionary:
	var tr: AnimationNodeStateMachineTransition = sm.get_transition(i)
	var out: Dictionary = {
		"from": str(sm.get_transition_from(i)),
		"to": str(sm.get_transition_to(i)),
		"switch": SWITCH[tr.switch_mode],
		"advance": ADVANCE[tr.advance_mode],
	}
	if not str(tr.advance_condition).is_empty():
		out.condition = str(tr.advance_condition)
	if not tr.advance_expression.is_empty():
		out.expression = tr.advance_expression
	if tr.xfade_time > 0.0:
		out.xfade = snappedf(tr.xfade_time, 0.0001)
	return out


func _connections(bt: AnimationNodeBlendTree) -> Array:
	var flat: Array = bt.get("node_connections")
	var out: Array = []
	for i: int in range(0, flat.size() - 2, 3):
		out.append({"to": str(flat[i]), "port": int(flat[i + 1]), "from": str(flat[i + 2])})
	return out


func _short(node: Object) -> String:
	return node.get_class().trim_prefix("AnimationNode")


func _new_node(type: String) -> Variant:
	var cls: String = "AnimationNode" + type if ClassDB.class_exists("AnimationNode" + type) else type
	if (
		not ClassDB.class_exists(cls)
		or not ClassDB.is_parent_class(cls, "AnimationNode")
		or not ClassDB.can_instantiate(cls)
	):
		var message: String = (
			(
				'Unknown node type "%s"; use Animation, StateMachine, BlendTree, Blend2, BlendSpace1D,'
				+ " OneShot, TimeScale, Transition…"
			)
			% type
		)
		return ctx.err(message)
	return ClassDB.instantiate(cls)
