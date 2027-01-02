extends RefCounted
## Live game state: scene tree, properties, calls, signals, pause and time, watches and waits.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const Snippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")

const MAX_WATCH_FRAMES := 3600
const MAX_CHANGES := 20
const MAX_SERIES := 120
## Helpers of an evaluator's GDScript form: what a node script would call on itself goes to the
## scene.
const SCENE_HELPERS := """
func get_tree() -> SceneTree:
	return tree


func get_node(path: NodePath) -> Node:
	return scene.get_node(path)


func get_node_or_null(path: NodePath) -> Node:
	return scene.get_node_or_null(path)


func has_node(path: NodePath) -> bool:
	return scene.has_node(path)
"""

var rt: McpRuntimeCore


## The one evaluator of godot_game wait/watch and godot_scenario assert/wait: a Callable returning
## the value of `expression` now, or an error Dictionary. Expression first, with `tree`, `scene`
## and `root`, the autoloads and engine singletons bound and the current scene as the base object
## (so get_node(…) works bare). What Expression cannot parse (casts, &"…" and ^"…") is compiled as
## GDScript with the same names, where get_tree(), get_node() and has_node() go to the scene.
static func evaluator(rt: McpRuntimeCore, expression: String) -> Variant:
	if expression.strip_edges().is_empty():
		return rt.err('Pass an expression, e.g. "GameState.score > 0".')
	var tree: SceneTree = rt.get_tree()
	var names: PackedStringArray = PackedStringArray(["tree", "scene", "root"])
	var inputs: Array = [tree, null, tree.root]
	for prop: Dictionary in ProjectSettings.get_property_list():
		var key: String = prop.name
		var singleton: Node = (
			tree.root.get_node_or_null(NodePath(key.trim_prefix("autoload/")))
			if key.begins_with("autoload/")
			else null
		)
		if singleton != null and not names.has(singleton.name):
			names.append(singleton.name)
			inputs.append(singleton)
	# Expression does not resolve engine singletons (OS, Engine, Input…) by itself.
	for singleton_name: String in Engine.get_singleton_list():
		if not names.has(singleton_name):
			names.append(singleton_name)
			inputs.append(Engine.get_singleton(singleton_name))
	var expr: Expression = Expression.new()
	if expr.parse(expression, names) != OK:
		return _gdscript_evaluator(rt, expression, expr.get_error_text())
	return func() -> Variant:
		inputs[1] = tree.current_scene
		var v: Variant = expr.execute(inputs, tree.current_scene, false)
		if expr.has_execute_failed():
			return rt.err("`%s` failed: %s." % [expression, expr.get_error_text()])
		return v


## Path relative to the current scene ("." for it), absolute for nodes outside it.
static func label(tree: SceneTree, n: Node) -> String:
	var scene: Node = tree.current_scene
	if scene != null and (n == scene or scene.is_ancestor_of(n)):
		return "." if n == scene else str(scene.get_path_to(n))
	return str(n.get_path())


static func type_name(n: Node) -> String:
	var cls: String = script_class(n)
	return n.get_class() if cls.is_empty() else "%s:%s" % [n.get_class(), cls]


## True if `n` is of engine class, script class (global name or file) or group `type`.
static func matches_type(n: Node, type: String) -> bool:
	return type.is_empty() or n.is_class(type) or script_class(n) == type or n.is_in_group(type)


static func script_class(n: Node) -> String:
	var script: Script = n.get_script()
	if script == null:
		return ""
	var global_name: String = String(script.get_global_name())
	if not global_name.is_empty():
		return global_name
	return script.resource_path.get_file()


## `expression` compiled as GDScript (see evaluator); autoloads are global names there.
static func _gdscript_evaluator(
	rt: McpRuntimeCore, expression: String, expression_error: String
) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var log: Object = Snippet.logger()
	var compiled: Dictionary = Snippet.compile(
		"return (%s)\n%s" % [expression, SCENE_HELPERS], Snippet.GAME_TYPES
	)
	if compiled.has("_error"):
		return rt.err(
			(
				"Cannot parse `%s` as an Expression (%s) or as GDScript (%s)."
				% [
					expression,
					expression_error,
					str(compiled._error).trim_prefix("The snippet does not compile at line 1: "),
				]
			)
		)
	var instance: Object = (compiled.script as GDScript).new()
	instance.set("tree", tree)
	instance.set("root", tree.root)
	return func() -> Variant:
		instance.set("scene", tree.current_scene)
		var start: int = log.call("cursor") if log != null else 0
		var v: Variant = instance.call("run")
		if log != null:
			for entry: Dictionary in log.call("since", start):
				if entry.kind == "script" and str(entry.file) == compiled.path:
					return rt.err("`%s` failed: %s" % [expression, entry.text])
		return v


func methods() -> Dictionary:
	return {
		"game.tree": tree,
		"game.get": get_values,
		"game.set": set_value,
		"game.call": call_method,
		"game.emit": emit,
		"game.pause": pause,
		"game.step": step,
		"game.watch": watch,
		"game.wait": wait,
		"game.locale": locale,
	}


## Nodes under `node` (default /root) as "path (Class)", depth-first, paged.
func tree(p: Dictionary) -> Variant:
	var start: Variant = rt.find_node(str(p.get("node", "/root")))
	if typeof(start) == TYPE_DICTIONARY:
		return start
	var type_filter: String = str(p.get("type", ""))
	var group: String = str(p.get("group", ""))
	# A search (pattern, type or group) looks at the whole tree unless a depth is given.
	var searching: bool = not (type_filter + group + str(p.get("pattern", ""))).is_empty()
	var max_depth: int = int(p.get("depth", 1 << 30 if searching else 4))
	var name_re: RegEx = null
	if not str(p.get("pattern", "")).is_empty():
		name_re = RegEx.create_from_string(str(p.pattern))
		if not name_re.is_valid():
			return rt.err("pattern is not a valid regular expression.")
	var offset: int = int(p.get("offset", 0))
	var limit: int = int(p.get("limit", 200))
	var lines: Array[String] = []
	var matched: int = 0
	var deeper: bool = false
	var stack: Array = [[start, 0]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node = item[0]
		var depth: int = item[1]
		var ok: bool = matches_type(n, type_filter) and (group.is_empty() or n.is_in_group(group))
		if ok and name_re != null:
			ok = name_re.search(String(n.name)) != null
		if ok:
			if matched >= offset and lines.size() < limit:
				lines.append("%s (%s)" % [label(rt.get_tree(), n), type_name(n)])
			matched += 1
		if depth >= max_depth:
			if n.get_child_count() > 0:
				deeper = true
			continue
		for i: int in range(n.get_child_count() - 1, -1, -1):
			stack.append([n.get_child(i), depth + 1])
	var out: Dictionary = {"nodes": lines}
	if matched > offset + lines.size():
		out.total = matched
		out.next_offset = offset + lines.size()
	if deeper:
		out.depth_limited = max_depth
	return out


## One property (`property`, may be "position:x"), or the node's interesting properties.
func get_values(p: Dictionary) -> Variant:
	var n: Variant = rt.find_node(str(p.get("node", ".")))
	if typeof(n) == TYPE_DICTIONARY:
		return n
	var node: Node = n
	var prop: String = str(p.get("property", ""))
	if not prop.is_empty():
		if not _has_property(node, prop):
			return rt.err('%s has no property "%s".' % [label(rt.get_tree(), node), prop])
		return {"value": Value.to_json(node.get_indexed(NodePath(prop)))}
	var values: Dictionary = {}
	var cls: String = node.get_class()
	for info: Dictionary in node.get_property_list():
		var usage: int = info.usage
		var name: String = info.name
		if usage & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_SUBGROUP):
			continue
		if not (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) and not (usage & PROPERTY_USAGE_EDITOR):
			continue
		if name == "script" or name.begins_with("metadata/"):
			continue
		var v: Variant = node.get(name)
		if not (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) and ClassDB.class_exists(cls):
			var def: Variant = ClassDB.class_get_property_default_value(cls, name)
			if typeof(def) == typeof(v) and def == v:
				continue
		values[name] = Value.to_json(v)
	return {"node": label(rt.get_tree(), node), "type": type_name(node), "properties": values}


func set_value(p: Dictionary) -> Variant:
	var n: Variant = rt.find_node(str(p.get("node", ".")))
	if typeof(n) == TYPE_DICTIONARY:
		return n
	var node: Node = n
	var prop: String = str(p.get("property", ""))
	if not _has_property(node, prop):
		return rt.err('%s has no property "%s".' % [label(rt.get_tree(), node), prop])
	var parsed: Dictionary
	if prop.contains(":"):
		parsed = Value.from_json(p.get("value"), typeof(node.get_indexed(NodePath(prop))))
	else:
		parsed = Value.for_property(node, prop, p.get("value"))
	if parsed.has("_error"):
		return rt.err(parsed._error)
	node.set_indexed(NodePath(prop), parsed.value)
	return {
		"changed": ["%s:%s" % [label(rt.get_tree(), node), prop]],
		"value": Value.to_json(node.get_indexed(NodePath(prop))),
	}


func call_method(p: Dictionary) -> Variant:
	var n: Variant = rt.find_node(str(p.get("node", ".")))
	if typeof(n) == TYPE_DICTIONARY:
		return n
	var node: Node = n
	var method: String = str(p.get("method", ""))
	if not node.has_method(method):
		return rt.err('%s has no method "%s".' % [label(rt.get_tree(), node), method])
	var args: Variant = _args(p.get("args", []))
	if typeof(args) == TYPE_DICTIONARY:
		return args
	var expected: int = _method_arg_count(node, method)
	if expected >= 0 and args.size() > expected:
		var who: String = label(rt.get_tree(), node)
		return rt.err(
			"%s.%s takes at most %d arguments, got %d." % [who, method, expected, args.size()]
		)
	var result: Variant = await node.callv(method, args)
	return {"result": Value.to_data(result)}


func emit(p: Dictionary) -> Variant:
	var n: Variant = rt.find_node(str(p.get("node", ".")))
	if typeof(n) == TYPE_DICTIONARY:
		return n
	var node: Node = n
	var sig: String = str(p.get("signal", ""))
	if not node.has_signal(sig):
		return rt.err('%s has no signal "%s".' % [label(rt.get_tree(), node), sig])
	var args: Variant = _args(p.get("args", []))
	if typeof(args) == TYPE_DICTIONARY:
		return args
	var call_args: Array = [StringName(sig)]
	call_args.append_array(args)
	node.callv("emit_signal", call_args)
	return {"emitted": sig, "listeners": node.get_signal_connection_list(sig).size()}


## Pauses or resumes the tree and/or sets Engine.time_scale.
func pause(p: Dictionary) -> Variant:
	if p.has("paused"):
		rt.get_tree().paused = bool(p.paused)
	if p.has("time_scale"):
		Engine.time_scale = maxf(0.0, float(p.time_scale))
	return {"paused": rt.get_tree().paused, "time_scale": Engine.time_scale}


## Advances N frames while paused, then pauses again.
func step(p: Dictionary) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var frames: int = clampi(int(p.get("frames", 1)), 1, MAX_WATCH_FRAMES)
	tree.paused = false
	for i: int in frames:
		await tree.process_frame
	tree.paused = true
	return {"stepped": frames, "frame": Engine.get_process_frames(), "paused": true}


## Samples a property or expression every frame for N frames.
func watch(p: Dictionary) -> Variant:
	var sampler: Variant = _sampler(p)
	if typeof(sampler) == TYPE_DICTIONARY:
		return sampler
	var frames: int = clampi(int(p.get("frames", 60)), 1, MAX_WATCH_FRAMES)
	var tree: SceneTree = rt.get_tree()
	var samples: Array = []
	for i: int in frames:
		var v: Variant = sampler.call()
		if typeof(v) == TYPE_DICTIONARY and v.has("_error"):
			return v
		samples.append(v)
		if i < frames - 1:
			await tree.process_frame
	var out: Dictionary = {"frames": frames}
	var numeric: bool = samples.all(func(v: Variant) -> bool: return typeof(v) in [TYPE_INT, TYPE_FLOAT])
	if numeric:
		out.first = samples[0]
		out.last = samples[-1]
		out.min = samples.min()
		out.max = samples.max()
	var changes: Array = []
	var count: int = 0
	var prev: Variant = null
	for i: int in samples.size():
		var v: Variant = samples[i]
		if i == 0 or typeof(v) != typeof(prev) or v != prev:
			count += 1
			if changes.size() < MAX_CHANGES:
				changes.append([i, Value.to_json(v)])
		prev = v
	if count <= MAX_CHANGES:
		out.changes = changes
	else:
		out.changes = count
		if numeric and frames <= MAX_SERIES:
			out.series = samples
		else:
			out.first_changes = changes
	return out


## Waits for a node's signal (returns its arguments) or until a condition expression is truthy.
func wait(p: Dictionary) -> Variant:
	var timeout_ms: int = int(p.get("timeout_ms", 10000))
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	var start_frame: int = Engine.get_process_frames()
	if not str(p.get("signal", "")).is_empty():
		return await _wait_signal(p, timeout_ms, deadline, start_frame)
	return await _wait_condition(p, timeout_ms, deadline, start_frame)


## Sets TranslationServer's locale (when given) and returns the current one.
func locale(p: Dictionary) -> Variant:
	var wanted: String = str(p.get("locale", ""))
	if not wanted.is_empty():
		var available: PackedStringArray = TranslationServer.get_loaded_locales()
		TranslationServer.set_locale(wanted)
		var out: Dictionary = {"locale": TranslationServer.get_locale()}
		if (
			not available.is_empty()
			and not available.has(wanted)
			and not available.has(wanted.get_slice("_", 0))
		):
			out.warning = (
				"No translation is loaded for %s; loaded: %s." % [wanted, ", ".join(available)]
			)
		return out
	return {
		"locale": TranslationServer.get_locale(), "loaded": TranslationServer.get_loaded_locales(),
	}


func _wait_signal(p: Dictionary, timeout_ms: int, deadline: int, start_frame: int) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var n: Variant = rt.find_node(str(p.get("node", ".")))
	if typeof(n) == TYPE_DICTIONARY:
		return n
	var node: Node = n
	var sig: String = str(p.signal)
	if not node.has_signal(sig):
		return rt.err('%s has no signal "%s".' % [label(rt.get_tree(), node), sig])
	var got: Dictionary = {}
	var on_signal: Callable = func(
		a: Variant = null,
		b: Variant = null,
		c: Variant = null,
		d: Variant = null,
		e: Variant = null,
		f: Variant = null
	) -> void:
		if got.is_empty():
			got.args = [a, b, c, d, e, f]
	var argc: int = _signal_arg_count(node, sig)
	node.connect(sig, on_signal)
	while got.is_empty() and Time.get_ticks_msec() < deadline and is_instance_valid(node):
		await tree.process_frame
	if is_instance_valid(node) and node.is_connected(sig, on_signal):
		node.disconnect(sig, on_signal)
	if got.is_empty():
		return rt.err(
			(
				"Signal %s of %s was not emitted within %.1f s."
				% [sig, str(p.get("node", ".")), timeout_ms / 1000.0]
			)
		)
	var args: Array = []
	for i: int in clampi(argc, 0, 6):
		args.append(Value.to_json(got.args[i]))
	return {"signal": sig, "args": args, "frames": Engine.get_process_frames() - start_frame}


func _wait_condition(p: Dictionary, timeout_ms: int, deadline: int, start_frame: int) -> Variant:
	var tree: SceneTree = rt.get_tree()
	var condition: String = str(p.get("condition", ""))
	if condition.is_empty():
		return rt.err("Pass signal (with node) or condition.")
	var sampler: Variant = _sampler({"expression": condition})
	if typeof(sampler) == TYPE_DICTIONARY:
		return sampler
	var v: Variant = sampler.call()
	while not _is_error(v) and not v and Time.get_ticks_msec() < deadline:
		await tree.process_frame
		v = sampler.call()
	if _is_error(v):
		return v
	if not v:
		return rt.err(
			(
				"Condition `%s` was still false after %.1f s (last value %s)."
				% [condition, timeout_ms / 1000.0, Value.to_text(v)]
			)
		)
	return {
		"condition": true,
		"value": Value.to_json(v),
		"frames": Engine.get_process_frames() - start_frame,
	}


## Callable returning the current value of `node`+`property` or of `expression`, or an error dict.
func _sampler(p: Dictionary) -> Variant:
	var expression: String = str(p.get("expression", ""))
	if not expression.is_empty():
		return evaluator(rt, expression)
	var n: Variant = rt.find_node(str(p.get("node", ".")))
	if typeof(n) == TYPE_DICTIONARY:
		return n
	var node: Node = n
	var prop: String = str(p.get("property", ""))
	if prop.is_empty():
		return rt.err("Pass property (with node) or expression.")
	if not _has_property(node, prop):
		return rt.err('%s has no property "%s".' % [label(rt.get_tree(), node), prop])
	var path: NodePath = NodePath(prop)
	return func() -> Variant:
		if not is_instance_valid(node):
			return rt.err("The watched node was freed.")
		return node.get_indexed(path)


func _is_error(v: Variant) -> bool:
	return typeof(v) == TYPE_DICTIONARY and v.has("_error")


func _args(raw: Variant) -> Variant:
	var args: Array = []
	if typeof(raw) != TYPE_ARRAY:
		return rt.err("args must be an array of values.")
	for item: Variant in raw:
		var parsed: Dictionary = Value.from_json(item)
		if parsed.has("_error"):
			return rt.err(parsed._error)
		args.append(parsed.value)
	return args


func _has_property(node: Node, prop: String) -> bool:
	return not Value.property_info(node, prop.get_slice(":", 0)).is_empty()


func _method_arg_count(node: Node, method: String) -> int:
	for info: Dictionary in node.get_method_list():
		if info.name == method:
			if int(info.flags) & METHOD_FLAG_VARARG:
				return -1
			return info.args.size()
	return -1


func _signal_arg_count(node: Node, sig: String) -> int:
	for info: Dictionary in node.get_signal_list():
		if info.name == sig:
			return info.args.size()
	return 0
