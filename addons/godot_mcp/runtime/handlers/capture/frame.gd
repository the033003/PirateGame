extends RefCounted
## Where the staged camera of a screenshot goes to frame a node (godot_capture `frame`): the
## merged visual bounds of the node and its children, seen from `yaw`/`pitch` (degrees, world
## axes; yaw 0 looks along -Z, at a model's front) from a distance that fits them in the view.

const McpRuntimeCore := preload("res://addons/godot_mcp/runtime/runtime.gd")
const DEFAULT_PITCH := 20.0
const DEFAULT_FOV := 75.0
## Room left around a framed 2D node.
const MARGIN_2D := 0.9


## {place, model, zoom?} as capture.gd _aim returns it, or an error.
static func aim(rt: McpRuntimeCore, p: Dictionary) -> Dictionary:
	var found: Variant = rt.find_node(str(p.frame))
	if typeof(found) == TYPE_DICTIONARY:
		return found
	var n: Node = found
	if n is Node3D:
		return _aim_3d(rt, n, p)
	if n is CanvasItem:
		return _aim_2d(rt, n)
	return rt.err("%s is a %s; frame a Node3D or a 2D node." % [p.frame, n.get_class()])


static func _aim_3d(rt: McpRuntimeCore, n: Node3D, p: Dictionary) -> Dictionary:
	var box: AABB = bounds_3d(n)
	if box.size == Vector3.ZERO:
		return rt.err(
			"%s has no visible geometry to frame; frame a node with meshes under it." % p.frame
		)
	var center: Vector3 = box.get_center()
	var radius: float = maxf(box.size.length() / 2.0, 0.01)
	var fov: float = float(p.get("fov", DEFAULT_FOV))
	var distance: float = float(p.get("distance", radius / sin(deg_to_rad(fov) / 2.0)))
	var yaw: float = deg_to_rad(float(p.get("yaw", 0.0)))
	var pitch: float = deg_to_rad(float(p.get("pitch", DEFAULT_PITCH)))
	var dir: Vector3 = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	var up: Vector3 = Vector3.UP if absf(dir.y) < 0.99 else Vector3.FORWARD
	var place: Transform3D = Transform3D(Basis(), center + dir * distance).looking_at(center, up)
	return {"place": place, "model": null}


static func _aim_2d(rt: McpRuntimeCore, n: CanvasItem) -> Dictionary:
	var rect: Rect2 = bounds_2d(n)
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return rt.err("%s has no visible size to frame; frame a sprite or control." % n.name)
	var view: Vector2 = rt.get_tree().root.get_visible_rect().size
	var zoom: float = minf(view.x / rect.size.x, view.y / rect.size.y) * MARGIN_2D
	return {"place": rect.get_center(), "model": null, "zoom": Vector2(zoom, zoom)}


## World-space bounds of the visible geometry at and under `root` (empty if none).
static func bounds_3d(root: Node3D) -> AABB:
	var box: AABB = AABB()
	var found: bool = false
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not n is GeometryInstance3D or not (n as GeometryInstance3D).is_visible_in_tree():
			continue
		var geometry: GeometryInstance3D = n as GeometryInstance3D
		var part: AABB = geometry.global_transform * geometry.get_aabb()
		box = part if not found else box.merge(part)
		found = true
	return box


## Canvas-space bounds of the sprites and controls at and under `root`.
static func bounds_2d(root: CanvasItem) -> Rect2:
	var rect: Rect2 = Rect2()
	var found: bool = false
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if not n is CanvasItem or not (n as CanvasItem).is_visible_in_tree():
			continue
		var part: Rect2 = Rect2()
		if n is Control:
			part = (n as Control).get_global_rect()
		elif n.has_method("get_rect"):
			part = (n as CanvasItem).get_global_transform() * (n.call("get_rect") as Rect2)
		else:
			continue
		rect = part if not found else rect.merge(part)
		found = true
	return rect
