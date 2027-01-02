extends RefCounted
## Performance data from the running game: monitors, per-frame timings with pipeline compilation
## counters, and object counts by class (scene tree and orphan nodes) for leak diffs.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const McpSnippet := preload("res://addons/godot_mcp/runtime/handlers/exec.gd")
const MAX_FRAMES := 20000
## Names of the compact summary, also accepted in `names`.
const SUMMARY := [
	"fps",
	"process_max_ms",
	"physics_max_ms",
	"static_mb",
	"video_mb",
	"objects",
	"nodes",
	"orphan_nodes",
	"resources",
	"draw_calls",
	"primitives",
	"passes",
]

var rt: McpRuntimeCore
## "time_fps" -> Performance monitor index, from the engine's own enum (version-proof).
var _monitors: Dictionary = {}
var _pipeline: Array[int] = []


func setup() -> void:
	for constant: String in ClassDB.class_get_enum_constants("Performance", "Monitor"):
		if constant != "MONITOR_MAX":
			_monitors[constant.to_lower()] = ClassDB.class_get_integer_constant(
				"Performance", constant
			)
		if constant.begins_with("PIPELINE_COMPILATIONS_"):
			_pipeline.append(ClassDB.class_get_integer_constant("Performance", constant))


func methods() -> Dictionary:
	return {
		"perf.monitors": monitors,
		"perf.frames": frames,
		"perf.objects": objects,
		"perf.orphans": orphans,
	}


## Without names: a compact summary in friendly units, with the root viewport's draw calls,
## primitives and objects split by pass. With names: those values (summary names, engine monitor
## names, custom:<name>, or "all"). `settle` frames are skipped first; over `frames` frames each
## number becomes {min, avg, max}, since one frame can catch a full shadow redraw.
func monitors(p: Dictionary) -> Variant:
	var names: Array = p.get("names", [])
	var unknown: Array[String] = []
	for raw: String in names:
		var name: String = str(raw)
		if not (
			name == "all" or SUMMARY.has(name) or _monitors.has(name) or name.begins_with("custom:")
		):
			unknown.append(name)
	if not unknown.is_empty():
		return rt.err(
			(
				(
					"Unknown monitor %s; use summary names (fps, draw_calls, …), "
					+ "engine names like time_fps or render_total_draw_calls_in_frame, "
					+ 'custom:<name>, or "all".'
				)
				% ", ".join(unknown)
			)
		)
	for i: int in clampi(int(p.get("settle", 0)), 0, 3600):
		await rt.get_tree().process_frame
	var count: int = clampi(int(p.get("frames", 1)), 1, 3600)
	var samples: Array[Dictionary] = []
	for i: int in count:
		if i > 0 or int(p.get("settle", 0)) > 0:
			await rt.drawn_frame()
		var sample: Variant = _read(names)
		if typeof(sample) == TYPE_DICTIONARY and sample.has("_error"):
			return sample
		samples.append(sample)
	var result: Dictionary = samples[0] if count == 1 else _combine(samples, count)
	var units: Dictionary = {}
	for key: String in result:
		if not _monitors.has(key):
			continue
		if _seconds(key):
			units[key] = "s"
		elif key.begins_with("memory_") or key.ends_with("_mem_used"):
			units[key] = "bytes"
	if not units.is_empty():
		result.units = units
	return result


func _seconds(key: String) -> bool:
	return (key.begins_with("time_") and key != "time_fps") or key == "audio_output_latency"


## Samples every process frame for `seconds` (or `frames`): frame time, the process part (from the
## start of the process step to the draw) and the render part (draw submission, where pipelines
## compile), plus the cumulative pipeline compilation count. Performance's own time monitors are
## per-second maxima, so they cannot attribute a spike to a frame. `code`: a snippet compiled
## first and run once inside the first sampled frame, so a hitch it causes is measured.
func frames(p: Dictionary) -> Variant:
	var seconds: float = float(p.get("seconds", 0.0))
	var count: int = int(p.get("frames", 0))
	if seconds <= 0.0 and count <= 0:
		count = 120
	var tree: SceneTree = rt.get_tree()
	var bindings: Dictionary = {"tree": tree, "scene": tree.current_scene, "root": tree.root}
	var compiled: Dictionary = {}
	if p.has("code"):
		compiled = McpSnippet.compile(str(p.code), McpSnippet.GAME_TYPES)
		if compiled.has("_error"):
			return compiled
	var job: Dictionary = {}
	var frame_ms: Array[float] = []
	var process_ms: Array[float] = []
	var render_ms: Array[float] = []
	var compiles: Array[int] = []
	var marks: Dictionary = {"pre": 0, "post": 0}
	var on_pre: Callable = func() -> void: marks.pre = Time.get_ticks_usec()
	var on_post: Callable = func() -> void: marks.post = Time.get_ticks_usec()
	RenderingServer.frame_pre_draw.connect(on_pre)
	RenderingServer.frame_post_draw.connect(on_post)
	var kinds_before: Dictionary = _pipeline_kinds()
	await tree.process_frame
	var compile_start: int = _pipeline_total()
	var start: int = Time.get_ticks_usec()
	var last: int = start
	if not compiled.is_empty():
		_run_job(compiled, bindings, job)
	while frame_ms.size() < MAX_FRAMES:
		await tree.process_frame
		var now: int = Time.get_ticks_usec()
		frame_ms.append(_ms(now - last))
		if int(marks.pre) > last:
			process_ms.append(_ms(int(marks.pre) - last))
			render_ms.append(
				_ms(int(marks.post) - int(marks.pre)) if int(marks.post) > int(marks.pre) else 0.0
			)
		else:
			process_ms.append(_ms(now - last))
			render_ms.append(0.0)
		compiles.append(_pipeline_total())
		last = now
		if count > 0 and frame_ms.size() >= count:
			break
		if seconds > 0.0 and (now - start) / 1000000.0 >= seconds:
			break
	RenderingServer.frame_pre_draw.disconnect(on_pre)
	RenderingServer.frame_post_draw.disconnect(on_post)
	# A snippet that awaits beyond the sample gets up to 30 s more to finish, for its result.
	var until: int = Time.get_ticks_msec() + 30000
	while not compiled.is_empty() and not job.has("result") and Time.get_ticks_msec() < until:
		await tree.process_frame
	var kinds_after: Dictionary = _pipeline_kinds()
	var kinds: Dictionary = {}
	for kind: String in kinds_after:
		kinds[kind] = int(kinds_after[kind]) - int(kinds_before.get(kind, 0))
	return {
		"frame_ms": frame_ms,
		"capped": frame_ms.size() == MAX_FRAMES,
		"process_ms": process_ms,
		"render_ms": render_ms,
		"compile_start": compile_start,
		"compiles": compiles,
		"compile_kinds": kinds,
		"renderer": RenderingServer.get_current_rendering_method(),
		"display": DisplayServer.get_name(),
	}.merged({"exec": job.result} if job.has("result") else {})


## Runs a compiled snippet without blocking the caller past the snippet's first await.
func _run_job(compiled: Dictionary, bindings: Dictionary, job: Dictionary) -> void:
	job.result = await McpSnippet.run_compiled(compiled, bindings)


## Object totals plus nodes in the tree and orphan nodes (4.6+) counted by script class or class.
func objects(_p: Dictionary) -> Variant:
	var tree_counts: Dictionary = {}
	var stack: Array[Node] = [rt.get_tree().root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node == rt:
			continue
		_count(tree_counts, node)
		stack.append_array(node.get_children(true))
	var out: Dictionary = {
		"totals":
		{
			"objects": int(_mon("object_count")),
			"nodes": int(_mon("object_node_count")),
			"orphan_nodes": int(_mon("object_orphan_node_count")),
			"resources": int(_mon("object_resource_count")),
		},
		"tree": tree_counts,
		"memory_bytes": _memory(),
	}
	if ClassDB.class_has_method("Node", "get_orphan_node_ids"):
		var orphan_counts: Dictionary = {}
		for id: int in rt.call("get_orphan_node_ids"):
			var orphan: Object = instance_from_id(id)
			if orphan != null:
				_count(orphan_counts, orphan)
		out["orphans"] = orphan_counts
	return out


func _memory() -> Dictionary:
	var memory: Dictionary = {}
	for key: String in [
		"memory_static",
		"render_video_mem_used",
		"render_texture_mem_used",
		"render_buffer_mem_used",
	]:
		var available: bool = _monitors.has(key)
		if key.begins_with("render_") and DisplayServer.get_name() == "headless":
			available = false
		memory[key] = int(_mon(key)) if available else null
	return memory


func orphans(p: Dictionary) -> Dictionary:
	if not ClassDB.class_has_method("Node", "get_orphan_node_ids"):
		return rt.err("Use Godot 4.6+ in a debug run to inspect orphan nodes.")
	var rows: Array[Dictionary] = []
	for id: int in rt.call("get_orphan_node_ids"):
		var node: Node = instance_from_id(id) as Node
		if node == null:
			continue
		var script: Script = node.get_script() as Script
		rows.append({
			"id": str(id),
			"class": node.get_class(),
			"name": str(node.name),
			"script": script.resource_path if script else "",
			"queued": node.is_queued_for_deletion(),
		})
		if rows.size() >= int(p.get("limit", 5)):
			break
	return {"current": rows}


func _mon(name: String) -> float:
	return Performance.get_monitor(_monitors[name]) if _monitors.has(name) else 0.0


func _summary() -> Dictionary:
	return {
		"fps": _mon("time_fps"),
		"process_max_ms": roundf(_mon("time_process") * 100000.0) / 100.0,
		"physics_max_ms": roundf(_mon("time_physics_process") * 100000.0) / 100.0,
		"static_mb": roundf(_mon("memory_static") * 10.0 / 1048576.0) / 10.0,
		"video_mb": roundf(_mon("render_video_mem_used") * 10.0 / 1048576.0) / 10.0,
		"objects": int(_mon("object_count")),
		"nodes": int(_mon("object_node_count")),
		"orphan_nodes": int(_mon("object_orphan_node_count")),
		"resources": int(_mon("object_resource_count")),
		"draw_calls": int(_mon("render_total_draw_calls_in_frame")),
		"primitives": int(_mon("render_total_primitives_in_frame")),
		"passes": _passes(),
	}


## Draw calls, primitives and objects of the last frame by pass (visible, shadow, canvas).
func _passes() -> Dictionary:
	var root: Window = rt.get_tree().root
	var types: Dictionary = {
		"visible": Viewport.RENDER_INFO_TYPE_VISIBLE, "shadow": Viewport.RENDER_INFO_TYPE_SHADOW,
	}
	if ClassDB.class_has_integer_constant("Viewport", "RENDER_INFO_TYPE_CANVAS"):
		types.canvas = ClassDB.class_get_integer_constant("Viewport", "RENDER_INFO_TYPE_CANVAS")
	var out: Dictionary = {}
	for pass_name: String in types:
		out[pass_name] = {
			"draw_calls":
			root.get_render_info(types[pass_name], Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
			"primitives":
			root.get_render_info(types[pass_name], Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
			"objects":
			root.get_render_info(types[pass_name], Viewport.RENDER_INFO_OBJECTS_IN_FRAME),
		}
	return out


func _read(names: Array) -> Variant:
	if names.is_empty():
		return _summary()
	var summary: Dictionary = _summary()
	var custom: Array = Performance.get_custom_monitor_names()
	var out: Dictionary = {}
	for raw: String in names:
		var name: String = str(raw)
		if name == "all":
			for key: String in _monitors:
				out[key] = _mon(key)
			for c: StringName in custom:
				out["custom:%s" % c] = Performance.get_custom_monitor(c)
		elif summary.has(name):
			out[name] = summary[name]
		elif _monitors.has(name):
			out[name] = _mon(name)
		elif custom.has(StringName(name.trim_prefix("custom:"))):
			out[name] = Performance.get_custom_monitor(StringName(name.trim_prefix("custom:")))
		else:
			return rt.err(
				(
					"No custom monitor %s; the game registers: %s."
					% [
						name,
						", ".join(
							custom.map(func(c: StringName) -> String: return "custom:" + str(c))
						),
					]
				)
			)
	return out


## {min, avg, max} for every number of the samples (nested dictionaries kept as such).
func _combine(samples: Array[Dictionary], count: int) -> Dictionary:
	var out: Dictionary = {"frames": count}
	for key: String in samples[0]:
		var first: Variant = samples[0][key]
		if typeof(first) == TYPE_DICTIONARY:
			var nested: Array[Dictionary] = []
			for s: Dictionary in samples:
				nested.append(s[key])
			var combined: Dictionary = _combine(nested, count)
			combined.erase("frames")
			out[key] = combined
		elif typeof(first) in [TYPE_INT, TYPE_FLOAT]:
			var lo: float = first
			var hi: float = first
			var sum: float = 0.0
			for s: Dictionary in samples:
				var v: float = s[key]
				lo = minf(lo, v)
				hi = maxf(hi, v)
				sum += v
			# Raw time monitors use seconds. Rounding to hundredths hides sub-10 ms samples.
			var scale: float = 1000000.0 if _seconds(key) else 100.0
			out[key] = {"min": lo, "avg": roundf(sum * scale / count) / scale, "max": hi}
		else:
			out[key] = samples[-1][key]
	return out


func _ms(usec: int) -> float:
	return roundf(usec / 10.0) / 100.0


func _pipeline_total() -> int:
	var total: int = 0
	for index: int in _pipeline:
		total += int(Performance.get_monitor(index))
	return total


func _pipeline_kinds() -> Dictionary:
	var out: Dictionary = {}
	for name: String in _monitors:
		if name.begins_with("pipeline_compilations_"):
			out[name.trim_prefix("pipeline_compilations_")] = int(_mon(name))
	return out


func _count(counts: Dictionary, object: Object) -> void:
	var key: String = object.get_class()
	var script: Script = object.get_script() as Script
	if script != null:
		var global: String = String(script.get_global_name())
		key = global if not global.is_empty() else "%s(%s)" % [key, script.resource_path.get_file()]
	counts[key] = int(counts.get(key, 0)) + 1
