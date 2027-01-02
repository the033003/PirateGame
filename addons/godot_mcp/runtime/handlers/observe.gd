extends RefCounted
## Observation over time and space: a log of signal emissions, and nodes near a point or node.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const Game := preload("res://addons/godot_mcp/runtime/handlers/game.gd")

const MAX_NODES := 500
const MAX_FRAMES := 36000

var rt: McpRuntimeCore


func methods() -> Dictionary:
	return {"game.signals": signals, "game.near": near}


## Records signals emitted by `node` (comma-separated paths) and descendants up to `depth`,
## optionally only the comma-separated names in `signal`, for `seconds` or `frames`.
func signals(p: Dictionary) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var nodes: Array[Node] = []
	for path: String in str(p.get("node", ".")).split(",", false):
		var found: Variant = rt.find_node(path.strip_edges())
		if typeof(found) == TYPE_DICTIONARY:
			return found
		_collect(found, int(p.get("depth", 0)), nodes)
	var only: PackedStringArray = PackedStringArray()
	for name: String in str(p.get("signal", "")).split(",", false):
		only.append(name.strip_edges())
	var limit: int = int(p.get("limit", 100))
	var emitted: Array = []
	var counts: Dictionary = {"dropped": 0}
	var start_ms: int = Time.get_ticks_msec()
	var connections: Array = []
	for n: Node in nodes:
		for info: Dictionary in n.get_signal_list():
			var sig: String = info.name
			if not only.is_empty() and not only.has(sig):
				continue
			var argc: int = info.args.size()
			if argc > 6:
				continue
			var label: String = Game.label(tree, n)
			var record: Callable = func(
				a: Variant = null,
				b: Variant = null,
				c: Variant = null,
				d: Variant = null,
				e: Variant = null,
				f: Variant = null
			) -> void:
				if emitted.size() >= limit:
					counts.dropped += 1
					return
				var args: Array = []
				for v: Variant in [a, b, c, d, e, f].slice(0, argc):
					args.append(Value.to_json(v))
				emitted.append(
					{
						"t": snappedf((Time.get_ticks_msec() - start_ms) / 1000.0, 0.001),
						"node": label,
						"signal": sig,
						"args": args,
					}
				)
			n.connect(sig, record)
			connections.append([n, sig, record])
	if connections.is_empty():
		return rt.err("No matching signals to watch on %s." % str(p.get("node", ".")))
	if p.has("seconds"):
		var deadline: int = start_ms + int(float(p.seconds) * 1000.0)
		while Time.get_ticks_msec() < deadline:
			await tree.process_frame
	else:
		for i: int in clampi(int(p.get("frames", 60)), 1, MAX_FRAMES):
			await tree.process_frame
	for c: Array in connections:
		if is_instance_valid(c[0]) and c[0].is_connected(c[1], c[2]):
			c[0].disconnect(c[1], c[2])
	var out: Dictionary = {
		"emitted": emitted,
		"watched": connections.size(),
		"seconds": snappedf((Time.get_ticks_msec() - start_ms) / 1000.0, 0.001),
	}
	if counts.dropped > 0:
		out.dropped = counts.dropped
	return out


## Nodes nearest to a point (`point`, a Vector2/Vector3 literal) or to `node`, by global position.
## 2D compares Node2D and Control (rect center); 3D compares Node3D. Filter by class, script class
## or group.
func near(p: Dictionary) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var center: Variant = null
	var exclude: Node = null
	if p.has("point"):
		var parsed: Dictionary = Value.from_json(p.point)
		if parsed.has("_error"):
			return rt.err(parsed._error)
		center = parsed.value
		if typeof(center) == TYPE_VECTOR2I:
			center = Vector2(center)
		elif typeof(center) == TYPE_VECTOR3I:
			center = Vector3(center)
		if typeof(center) != TYPE_VECTOR2 and typeof(center) != TYPE_VECTOR3:
			return rt.err('point must be a Vector2 or Vector3 literal, like "Vector2(100, 200)".')
	else:
		var found: Variant = rt.find_node(str(p.get("node", ".")))
		if typeof(found) == TYPE_DICTIONARY:
			return found
		exclude = found
		center = _position(exclude)
		if center == null:
			return rt.err(
				(
					"%s has no position; pass a Node2D, Control or Node3D, or point."
					% Game.label(tree, exclude)
				)
			)
	var type: String = str(p.get("type", ""))
	var radius: float = float(p.get("radius", INF))
	var hits: Array = []
	var stack: Array[Node] = [tree.root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for child: Node in n.get_children():
			stack.append(child)
		if n == exclude or not Game.matches_type(n, type):
			continue
		var pos: Variant = _position(n)
		if pos == null or typeof(pos) != typeof(center):
			continue
		var dist: float = center.distance_to(pos)
		if dist <= radius:
			hits.append([dist, n, pos])
	hits.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var limit: int = int(p.get("limit", 10))
	var out: Array = []
	for hit: Array in hits.slice(0, limit):
		out.append(
			{
				"node": Game.label(tree, hit[1]),
				"type": Game.type_name(hit[1]),
				"position": Value.to_json(hit[2]),
				"distance": snappedf(hit[0], 0.01),
			}
		)
	var result: Dictionary = {"center": Value.to_json(center), "nodes": out}
	if hits.size() > limit:
		result.total = hits.size()
	return result


func _position(n: Node) -> Variant:
	if n is Node2D:
		return (n as Node2D).global_position
	if n is Control:
		return (n as Control).get_global_rect().get_center()
	if n is Node3D and n.is_inside_tree():
		return (n as Node3D).global_position
	return null


func _collect(n: Node, depth: int, into: Array[Node]) -> void:
	if into.size() >= MAX_NODES or into.has(n):
		return
	into.append(n)
	if depth > 0:
		for child: Node in n.get_children():
			_collect(child, depth - 1, into)
