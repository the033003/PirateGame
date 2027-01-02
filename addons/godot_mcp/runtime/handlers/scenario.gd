extends RefCounted
## Building blocks of godot_scenario: expression checks, waits (signals armed before the step that
## triggers them, conditions, seconds, frames) and soak metrics sampled every frame.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const Game := preload("res://addons/godot_mcp/runtime/handlers/game.gd")

var rt: McpRuntimeCore
## Armed signal latches: id -> {node, signal, callable, fired, label}.
var _latches: Dictionary = {}
var _next_latch: int = 1
var _monitor: Dictionary = {}


func methods() -> Dictionary:
	return {
		"scenario.eval": eval,
		"scenario.arm": arm,
		"scenario.wait": wait,
		"scenario.monitor": monitor,
	}


## {expr} -> {value}. Base object is the current scene; autoloads are available by name.
func eval(p: Dictionary) -> Variant:
	var v: Variant = _evaluate(str(p.get("expr", "")))
	if typeof(v) == TYPE_DICTIONARY and v.has("_error"):
		return v
	return {"value": Value.to_json(v)}


## {signal, node?} -> {latch}: starts listening now, so a later wait cannot miss the emission.
func arm(p: Dictionary) -> Variant:
	var path: String = str(p.get("node", "."))
	var n: Variant = rt.find_node(path)
	if typeof(n) == TYPE_DICTIONARY:
		return n
	var node: Node = n
	var sig: String = str(p.get("signal", ""))
	if not node.has_signal(sig):
		return rt.err('%s has no signal "%s".' % [path, sig])
	var id: int = _next_latch
	_next_latch += 1
	var latch: Dictionary = {"node": node, "signal": sig, "fired": false, "label": "%s of %s" % [sig, path]}
	var argc: int = 0
	for s: Dictionary in node.get_signal_list():
		if s.name == sig:
			argc = s.args.size()
	var mark: Callable = func() -> void: latch.fired = true
	latch.callable = mark.unbind(argc) if argc > 0 else mark
	node.connect(sig, latch.callable)
	_latches[id] = latch
	return {"latch": id}


## Waits for one of {latch} | {signal, node} | {condition} | {seconds} | {frames}; `timeout` in s.
func wait(p: Dictionary) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var start: int = Time.get_ticks_msec()
	var timeout: float = float(p.get("timeout", 10.0))
	var deadline: int = start + int(timeout * 1000.0)
	if p.has("seconds"):
		await tree.create_timer(float(p.seconds), true, false, true).timeout
		return {"waited": snappedf((Time.get_ticks_msec() - start) / 1000.0, 0.001)}
	if p.has("frames"):
		for i: int in clampi(int(p.frames), 0, 100000):
			await tree.process_frame
		return {"frames": int(p.frames)}
	if p.has("signal") or p.has("latch"):
		return await _wait_latch(p, start, timeout, deadline)
	return await _wait_condition(p, start, timeout, deadline)


## {op: "start"} begins per-frame sampling; {op: "stop"} returns FPS, memory, node/object counts.
## {op: "disarm"} drops every armed latch.
func monitor(p: Dictionary) -> Variant:
	var op: String = str(p.get("op", "start"))
	var tree: SceneTree = rt.get_tree()
	if op == "disarm":
		for id: int in _latches.keys():
			_disarm(id)
		return {"disarmed": true}
	if op == "start":
		if tree.process_frame.is_connected(_sample):
			tree.process_frame.disconnect(_sample)
		_monitor = {
			"start_usec": Time.get_ticks_usec(),
			"last_usec": Time.get_ticks_usec(),
			"frames": 0,
			"max_frame_usec": 0,
			"mem_start": Performance.get_monitor(Performance.MEMORY_STATIC),
			"mem_peak": Performance.get_monitor(Performance.MEMORY_STATIC),
			"nodes_start": Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			"objects_start": Performance.get_monitor(Performance.OBJECT_COUNT),
			"orphans_start": Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT),
		}
		tree.process_frame.connect(_sample)
		return {"started": true}
	if _monitor.is_empty():
		return rt.err("No soak monitor is running.")
	if tree.process_frame.is_connected(_sample):
		tree.process_frame.disconnect(_sample)
	var m: Dictionary = _monitor
	_monitor = {}
	var seconds: float = (Time.get_ticks_usec() - int(m.start_usec)) / 1000000.0
	var mb: float = 1.0 / (1024.0 * 1024.0)
	var mem_end: float = Performance.get_monitor(Performance.MEMORY_STATIC)
	return {
		"seconds": snappedf(seconds, 0.01),
		"fps":
		{
			"avg": snappedf(m.frames / maxf(seconds, 0.001), 0.1),
			"min": snappedf(1000000.0 / maxf(float(m.max_frame_usec), 1.0), 0.1),
		},
		"memory_mb":
		{
			"start": snappedf(m.mem_start * mb, 0.01),
			"end": snappedf(mem_end * mb, 0.01),
			"peak": snappedf(maxf(m.mem_peak, mem_end) * mb, 0.01),
		},
		"nodes": _growth(m.nodes_start, Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"objects": _growth(m.objects_start, Performance.get_monitor(Performance.OBJECT_COUNT)),
		"orphans":
		_growth(m.orphans_start, Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
	}


## Waits for {latch}, or for {signal, node} through a latch armed here.
func _wait_latch(p: Dictionary, start: int, timeout: float, deadline: int) -> Variant:
	var tree: SceneTree = rt.get_tree()
	if p.has("signal") and not p.has("latch"):
		var armed: Variant = arm(p)
		if armed.has("_error"):
			return armed
		p.latch = armed.latch
	var id: int = int(p.latch)
	if not _latches.has(id):
		return rt.err("Signal latch %d is unknown." % id)
	var latch: Dictionary = _latches[id]
	while not latch.fired and Time.get_ticks_msec() < deadline and is_instance_valid(latch.node):
		await tree.process_frame
	_disarm(id)
	if not latch.fired:
		return rt.err("Signal %s was not emitted within %.1f s." % [latch.label, timeout])
	return {
		"signal": latch.signal, "waited": snappedf((Time.get_ticks_msec() - start) / 1000.0, 0.001),
	}


## Waits until the {condition} expression is truthy.
func _wait_condition(p: Dictionary, start: int, timeout: float, deadline: int) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var condition: String = str(p.get("condition", ""))
	if condition.is_empty():
		return rt.err("A wait needs signal (with node), condition, seconds or frames.")
	var made: Variant = Game.evaluator(rt, condition)
	if typeof(made) == TYPE_DICTIONARY:
		return made
	var evaluate: Callable = made
	while true:
		var v: Variant = evaluate.call()
		if typeof(v) == TYPE_DICTIONARY and v.has("_error"):
			return v
		if v:
			return {
				"condition": true,
				"waited": snappedf((Time.get_ticks_msec() - start) / 1000.0, 0.001),
			}
		if Time.get_ticks_msec() >= deadline:
			return rt.err(
				"Condition `%s` was still %s after %.1f s." % [condition, Value.to_text(v), timeout]
			)
		await tree.process_frame
	return {}


func _sample() -> void:
	var now: int = Time.get_ticks_usec()
	_monitor.frames += 1
	_monitor.max_frame_usec = maxi(int(_monitor.max_frame_usec), now - int(_monitor.last_usec))
	_monitor.last_usec = now
	_monitor.mem_peak = maxf(
		float(_monitor.mem_peak), Performance.get_monitor(Performance.MEMORY_STATIC)
	)


func _growth(start: float, end: float) -> Dictionary:
	return {"start": int(start), "end": int(end), "growth": int(end - start)}


func _disarm(id: int) -> void:
	var latch: Dictionary = _latches.get(id, {})
	_latches.erase(id)
	if latch.is_empty() or not is_instance_valid(latch.node):
		return
	var node: Node = latch.node
	if node.is_connected(latch.signal, latch.callable):
		node.disconnect(latch.signal, latch.callable)


func _evaluate(expression: String) -> Variant:
	var f: Variant = Game.evaluator(rt, expression)
	if typeof(f) == TYPE_DICTIONARY:
		return f
	var evaluate: Callable = f
	return evaluate.call()
