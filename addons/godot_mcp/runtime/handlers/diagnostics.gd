extends RefCounted

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const Value := preload("res://addons/godot_mcp/core/value.gd")
const Game := preload("res://addons/godot_mcp/runtime/handlers/game.gd")
const NOT_SYNCED := (
	"The %s navigation map has not synchronized; check the regions and wait a physics frame."
)

var rt: McpRuntimeCore


func methods() -> Dictionary:
	return {"game.visibility": visibility, "physics.path": path}


func visibility(p: Dictionary) -> Variant:
	var found: Variant = rt.find_node(str(p.get("node", ".")))
	if not found is Node:
		return found
	var n: Node = found
	var reasons: Array[String] = []
	var out: Dictionary = {"node": Game.label(rt.get_tree(), n), "reasons": reasons}
	if n is CanvasItem:
		_canvas(n, out, reasons)
	elif n is Node3D:
		_spatial(n, out, reasons)
	else:
		return rt.err("Choose a CanvasItem or Node3D in the running game.")
	out.visible_in_tree = n.call("is_visible_in_tree")
	if not out.visible_in_tree and reasons.is_empty():
		reasons.append("Not visible in the scene tree.")
	return out


func _canvas(n: CanvasItem, out: Dictionary, reasons: Array[String]) -> void:
	var viewport: Viewport = n.get_viewport()
	var rect: Rect2 = Rect2()
	if n is Control:
		rect = Rect2(Vector2.ZERO, (n as Control).size)
	elif n is Sprite2D:
		rect = (n as Sprite2D).get_rect()
		if not (n as Sprite2D).texture:
			reasons.append("Sprite has no texture.")
	if rect.has_area():
		rect = n.get_global_transform_with_canvas() * rect
		out.rect = Value.to_text(rect)
		if not viewport.get_visible_rect().intersects(rect):
			reasons.append("Outside the viewport.")
	if n.self_modulate.a == 0:
		reasons.append("Self modulation is transparent.")
	var current: CanvasItem = n
	while current:
		var label: String = Game.label(rt.get_tree(), current)
		if not current.visible:
			reasons.append("%s is hidden." % label)
		if current.modulate.a == 0:
			reasons.append("%s is transparent." % label)
		if (current.visibility_layer & viewport.canvas_cull_mask) == 0:
			reasons.append("%s is excluded by the canvas cull mask." % label)
		var parent: Control = current as Control
		if current != n and parent != null and parent.clip_contents and rect.has_area():
			var clip: Rect2 = Rect2(Vector2.ZERO, parent.size)
			if not (parent.get_global_transform_with_canvas() * clip).intersects(rect):
				reasons.append("Clipped by %s." % label)
		current = current.get_parent() as CanvasItem
	var layer: CanvasLayer = n.get_canvas_layer_node()
	if layer and not layer.visible:
		reasons.append("%s is hidden." % Game.label(rt.get_tree(), layer))


func _spatial(n: Node3D, out: Dictionary, reasons: Array[String]) -> void:
	var parent: Node3D = n
	while parent:
		if not parent.visible:
			reasons.append("%s is hidden." % Game.label(rt.get_tree(), parent))
		parent = parent.get_parent_node_3d()
	var camera: Camera3D = n.get_viewport().get_camera_3d()
	if camera == null:
		reasons.append("No active Camera3D.")
		return
	out.camera = Game.label(rt.get_tree(), camera)
	if not n is VisualInstance3D:
		out.origin_in_view = camera.is_position_in_frustum(n.global_position)
		if not out.origin_in_view:
			out.note = "The origin is outside the camera view. Visible children may extend into it."
		return
	var visual: VisualInstance3D = n as VisualInstance3D
	if (visual.layers & camera.cull_mask) == 0:
		reasons.append("Camera cull mask excludes this layer.")
	var box: AABB = n.global_transform * visual.get_aabb()
	out.bounds = Value.to_text(box)
	var distance: float = camera.global_position.distance_to(box.get_center())
	out.distance = snappedf(distance, 0.01)
	if visual is GeometryInstance3D:
		var geo: GeometryInstance3D = visual as GeometryInstance3D
		if geo.transparency >= 1.0:
			reasons.append("Geometry is transparent.")
		var end: float = geo.visibility_range_end
		if distance < geo.visibility_range_begin or (end > 0 and distance > end):
			reasons.append("Outside the geometry visibility range.")
	for plane: Plane in camera.get_frustum():
		if plane.is_point_over(box.get_support(-plane.normal)):
			reasons.append("Outside the camera frustum.")
			break


func path(p: Dictionary) -> Variant:
	var start: Variant = Value.parse_literal(p.from).get("value")
	var end: Variant = Value.parse_literal(p.to).get("value")
	if typeof(start) != typeof(end) or not typeof(start) in [TYPE_VECTOR2, TYPE_VECTOR3]:
		return rt.err("Pass from and to as two Vector2 or two Vector3 points.")
	var root: Window = rt.get_tree().root
	var mask: int = int(p.get("mask", 1))
	var points: Variant
	if start is Vector2:
		var map: RID = root.find_world_2d().navigation_map
		if NavigationServer2D.map_get_regions(map).is_empty():
			return rt.err("No navigation regions in the 2D map; add a NavigationRegion2D first.")
		if NavigationServer2D.map_get_iteration_id(map) == 0:
			return rt.err(NOT_SYNCED % "2D")
		points = NavigationServer2D.map_get_path(map, start, end, true, mask)
	else:
		var map: RID = root.find_world_3d().navigation_map
		if NavigationServer3D.map_get_regions(map).is_empty():
			return rt.err("No navigation regions in the 3D map; add a NavigationRegion3D first.")
		if NavigationServer3D.map_get_iteration_id(map) == 0:
			return rt.err(NOT_SYNCED % "3D")
		points = NavigationServer3D.map_get_path(map, start, end, true, mask)
	var length: float = 0.0
	var shown: Array = []
	for i: int in points.size():
		if i > 0:
			length += points[i - 1].distance_to(points[i])
		if i < int(p.get("limit", 20)):
			shown.append(Value.to_text(points[i]))
	var tolerance: float = float(p.get("tolerance", 0.1))
	var reached: bool = (
		not points.is_empty()
		and start.distance_to(points[0]) <= tolerance
		and end.distance_to(points[-1]) <= tolerance
	)
	return {"reachable": reached, "length": length, "points": shown, "total": points.size()}
