@tool
extends RefCounted
## Signal connections saved with the scene (CONNECT_PERSIST): connect, disconnect and list.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")

var ctx: McpContext


func methods() -> Dictionary:
	return {
		"signal.connect": connect_signal,
		"signal.disconnect": disconnect_signal,
		"signal.list": list,
	}


func connect_signal(p: Dictionary) -> Variant:
	var e: Array = _ends(p)
	if e.size() == 1:
		return e[0]
	var root: Node = e[0]
	var source: Node = e[1]
	var target: Node = e[2]
	var sig: String = str(p.get("name", ""))
	var method: String = str(p.get("method", ""))
	if not target.has_method(method):
		return ctx.err(
			(
				"%s has no method %s; add `func %s(...)` to its script first."
				% [ctx.rel(root, target), method, method]
			)
		)
	var callable: Callable = Callable(target, method)
	if source.is_connected(sig, callable):
		return ctx.err("%s is already connected." % _label(root, source, sig, target, method))
	var label: String = _label(root, source, sig, target, method)
	var ur: EditorUndoRedoManager = ctx.begin("connect " + label, root)
	ur.add_do_method(source, "connect", sig, callable, CONNECT_PERSIST)
	ur.add_undo_method(source, "disconnect", sig, callable)
	ctx.commit(root.scene_file_path)
	return {"changed": [label]}


func disconnect_signal(p: Dictionary) -> Variant:
	var e: Array = _ends(p)
	if e.size() == 1:
		return e[0]
	var root: Node = e[0]
	var source: Node = e[1]
	var target: Node = e[2]
	var sig: String = str(p.get("name", ""))
	var method: String = str(p.get("method", ""))
	var label: String = _label(root, source, sig, target, method)
	for c: Dictionary in source.get_signal_connection_list(sig):
		var callable: Callable = c.callable
		if callable.get_object() == target and callable.get_method() == method:
			var ur: EditorUndoRedoManager = ctx.begin("disconnect " + label, root)
			ur.add_do_method(source, "disconnect", sig, callable)
			ur.add_undo_method(source, "connect", sig, callable, int(c.flags))
			ctx.commit(root.scene_file_path)
			return {"changed": [label]}
	return ctx.err("%s is not connected; see action list." % label)


## Persistent connections the scene file saves, as "from:signal -> to:method": ends anywhere
## in the scene (inside instances too), except connections an instanced scene's own file holds.
## `node` limits to connections touching it (with `deep`, touching it or a descendant).
func list(p: Dictionary) -> Variant:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return root
	var only: Node = null
	if not str(p.get("node", "")).is_empty():
		var picked: Variant = ctx.node(root, str(p.node))
		if ctx.is_err(picked):
			return picked
		only = picked
	var deep: bool = bool(p.get("deep", false))
	var limit: int = int(p.get("limit", 100))
	var offset: int = int(p.get("offset", 0))
	var states: Dictionary = {}
	var rows: Array = []
	var total: int = 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for i: int in range(n.get_child_count() - 1, -1, -1):
			stack.append(n.get_child(i))
		for info: Dictionary in n.get_signal_list():
			for c: Dictionary in n.get_signal_connection_list(info.name):
				if not int(c.flags) & CONNECT_PERSIST:
					continue
				var target: Object = (c.callable as Callable).get_object()
				if (
					not target is Node
					or not (target == root or (root as Node).is_ancestor_of(target))
				):
					continue
				if (
					only != null
					and not _touches(only, n, deep)
					and not _touches(only, target, deep)
				):
					continue
				var method: StringName = (c.callable as Callable).get_method()
				if _saved_elsewhere(root, n, info.name, target, method, states):
					continue
				total += 1
				if total > offset and rows.size() < limit:
					var row: String = _label(root, n, info.name, target, method)
					if int(c.flags) & CONNECT_DEFERRED:
						row += " (deferred)"
					if int(c.flags) & CONNECT_ONE_SHOT:
						row += " (one_shot)"
					rows.append(row)
	var out: Dictionary = {"total": total, "connections": rows}
	if offset + rows.size() < total:
		out.next_offset = offset + rows.size()
	return out


## [root, source, target] or [error].
func _ends(p: Dictionary) -> Array:
	var root: Variant = ctx.scene_root(str(p.get("scene", "")))
	if ctx.is_err(root):
		return [root]
	var source: Variant = ctx.node(root, str(p.get("node", "")))
	if ctx.is_err(source):
		return [source]
	var target: Variant = ctx.node(root, str(p.get("target", "")))
	if ctx.is_err(target):
		return [target]
	var sig: String = str(p.get("name", ""))
	if not (source as Node).has_signal(sig):
		var best: String = ""
		var best_score: float = 0.0
		for info: Dictionary in (source as Node).get_signal_list():
			if str(info.name).similarity(sig) > best_score:
				best_score = str(info.name).similarity(sig)
				best = info.name
		var hint: String = ' Did you mean "%s"?' % best if best_score > 0.5 else ""
		return [
			ctx.err(
				(
					'%s (%s) has no signal "%s".%s'
					% [ctx.rel(root, source), (source as Node).get_class(), sig, hint]
				)
			),
		]
	return [root, source, target]


func _label(root: Node, source: Node, sig: String, target: Node, method: String) -> String:
	return "%s:%s -> %s:%s" % [ctx.rel(root, source), sig, ctx.rel(root, target), method]


func _touches(only: Node, n: Node, deep: bool) -> bool:
	return n == only or (deep and only.is_ancestor_of(n))


## True when an instanced (or inherited) scene's own file already holds the connection, so
## saving this scene leaves it out. Follows the ownership walk of PackedScene.pack().
func _saved_elsewhere(
	root: Node, from: Node, sig: String, to: Node, method: String, states: Dictionary
) -> bool:
	var common: Node = from
	while common != to and not common.is_ancestor_of(to):
		common = common.get_parent()
	if common != root and common.scene_file_path.is_empty():
		common = common.owner
	while common != null:
		var state: SceneState = _state_of(common, root, states)
		var from_path: String = str(common.get_path_to(from))
		var to_path: String = str(common.get_path_to(to))
		while state != null:
			for i: int in state.get_connection_count():
				if (
					str(state.get_connection_source(i)) == from_path
					and state.get_connection_signal(i) == sig
					and str(state.get_connection_target(i)) == to_path
					and state.get_connection_method(i) == method
				):
					return true
			state = _base_of(state)
		if common == root:
			break
		common = common.owner
	return false


## The saved state an instance comes from; for the scene root, the scene it inherits (if any).
func _state_of(n: Node, root: Node, states: Dictionary) -> SceneState:
	var key: String = ("root:" if n == root else "") + n.scene_file_path
	if not states.has(key):
		var state: SceneState = null
		if not n.scene_file_path.is_empty() and ResourceLoader.exists(n.scene_file_path):
			var packed: PackedScene = load(n.scene_file_path) as PackedScene
			if packed != null:
				state = packed.get_state()
				if n == root:
					state = _base_of(state)
		states[key] = state
	return states[key]


func _base_of(state: SceneState) -> SceneState:
	if state.get_node_count() == 0:
		return null
	var base: PackedScene = state.get_node_instance(0)
	return base.get_state() if base != null else null
