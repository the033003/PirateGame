@tool
extends RefCounted
## godot_editor camera: read and move the editor's 2D canvas view and 3D viewport camera.
## Godot binds no setters for these, so moves go through the editor's own controls (zoom
## widget, center_at, the 3D View menu), which keeps the developer's navigation consistent.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const Common := preload("res://addons/godot_mcp/editor/content/common.gd")

## 3D View menu shortcuts and their English labels (Godot 4.4 cannot look shortcuts up).
const VIEW_ITEMS := {
	"top": ["spatial_editor/top_view", "Top View"],
	"bottom": ["spatial_editor/bottom_view", "Bottom View"],
	"left": ["spatial_editor/left_view", "Left View"],
	"right": ["spatial_editor/right_view", "Right View"],
	"front": ["spatial_editor/front_view", "Front View"],
	"rear": ["spatial_editor/rear_view", "Rear View"],
	"focus": ["spatial_editor/focus_selection", "Focus Selection"],
	"switch":
	["spatial_editor/switch_perspective_orthogonal", "Switch Perspective/Orthogonal View"],
}

var ctx: McpContext


func methods() -> Dictionary:
	return {"editor.camera": camera}


func camera(p: Dictionary) -> Variant:
	var target: String = str(p.get("target", ""))
	if target.is_empty():
		target = "3d" if Common.current_screen() == "3D" else "2d"
	if target == "2d":
		return await _camera_2d(p)
	if target == "3d":
		return await _camera_3d(p)
	return ctx.err('Unknown target "%s"; use 2d or 3d.' % target)


func _camera_2d(p: Dictionary) -> Variant:
	if p.get("view") != null:
		return ctx.err('view applies to the 3D camera; pass target: "3d".')
	var editor: Node = _find(EditorInterface.get_base_control(), "CanvasItemEditor")
	if editor == null:
		return ctx.err("The 2D editor was not found.")
	var moves: bool = p.get("zoom") != null or p.get("center") != null or p.get("node") != null
	var tree: SceneTree = ctx.plugin.get_tree()
	if moves:
		var before: String = ctx.current_scene_path()
		if not str(p.get("scene", "")).is_empty():
			var opened: Variant = ctx.scene_root(str(p.scene))
			if ctx.is_err(opened):
				return opened
		var switched: bool = not (editor as Control).is_visible_in_tree()
		EditorInterface.set_main_screen_editor("2D")
		# A tab switch (or a scene edited in the background) restores that scene's saved view a few
		# frames later, which would overwrite a move made right away.
		if switched or ctx.current_scene_path() != before:
			for i: int in 3:
				await tree.process_frame
	if p.get("zoom") != null:
		var zoomed: Variant = _zoom_2d(editor, float(p.zoom))
		if ctx.is_err(zoomed):
			return zoomed
	var point: Variant = _point_2d(p)
	if ctx.is_err(point):
		return point
	if point != null:
		editor.call("center_at", point)
	if moves:
		await tree.process_frame
	var view: Dictionary = _view_2d()
	# The view can still be restored once after the move; put it back where it was asked to be.
	if point != null and (view.center as Vector2).distance_to(point) > 2.0 / float(view.zoom):
		if p.get("zoom") != null:
			_find(editor, "EditorZoomWidget").emit_signal("zoom_changed", float(p.zoom))
		editor.call("center_at", point)
		for i: int in 2:
			await tree.process_frame
		view = _view_2d()
	return {
		"target": "2d",
		"zoom": snappedf(view.zoom, 0.0001),
		"center": ctx.out((view.center as Vector2).snappedf(0.01)),
	}


## Sets the 2D view's zoom through the editor's zoom widget. Returns null or an error.
func _zoom_2d(editor: Node, zoom: float) -> Variant:
	if zoom <= 0.0:
		return ctx.err("zoom must be greater than 0 (1 = 100%).")
	var widget: Node = _find(editor, "EditorZoomWidget")
	if widget == null:
		return ctx.err("The 2D zoom control was not found.")
	widget.emit_signal("zoom_changed", zoom)
	return null


## The point to center the 2D view on: params.node (a Node2D or Control), params.center or null.
## Returns an error if either does not resolve.
func _point_2d(p: Dictionary) -> Variant:
	var point: Variant = null
	if p.get("node") != null:
		var n: Variant = ctx.target_node(p)
		if ctx.is_err(n):
			return n
		if n is Node2D:
			point = (n as Node2D).global_position
		elif n is Control:
			point = (n as Control).get_global_rect().get_center()
		else:
			return ctx.err(
				(
					"%s is a %s; the 2D view centers on Node2D or Control nodes."
					% [p.node, (n as Node).get_class()]
				)
			)
	elif p.get("center") != null:
		var parsed: Dictionary = ctx.parse(p.center, TYPE_VECTOR2)
		if parsed.has("_error"):
			return parsed
		point = parsed.value
	return point


func _view_2d() -> Dictionary:
	var viewport: SubViewport = EditorInterface.get_editor_viewport_2d()
	var xform: Transform2D = viewport.global_canvas_transform
	var zoom_now: float = xform.x.x
	return {"zoom": zoom_now, "center": (Vector2(viewport.size) / 2.0 - xform.origin) / zoom_now}


func _camera_3d(p: Dictionary) -> Variant:
	if p.get("zoom") != null or p.get("center") != null:
		return ctx.err('zoom and center apply to the 2D view; pass target: "2d".')
	var viewport: SubViewport = EditorInterface.get_editor_viewport_3d(0)
	var host: Node = viewport
	while host != null and not host.is_class("Node3DEditorViewport"):
		host = host.get_parent()
	if host == null:
		return ctx.err("The 3D editor viewport was not found.")
	var cam: Camera3D = viewport.get_camera_3d()
	var plan: Variant = _plan_3d(p)
	if ctx.is_err(plan):
		return plan
	var steps: Array[String] = plan.steps
	var projection: String = plan.projection
	if steps.is_empty() and projection.is_empty():
		return _state_3d(cam)
	EditorInterface.set_main_screen_editor("3D")
	var tree: SceneTree = ctx.plugin.get_tree()
	await tree.process_frame
	var pressed: Variant = await _press_3d(host, cam, steps, projection)
	if ctx.is_err(pressed):
		return pressed
	# The editor does not draw very small easing steps, so the camera can hold still for a few
	# frames and then move once more. Wait for a pause.
	var last: Transform3D = cam.global_transform
	var moved: int = Time.get_ticks_msec()
	var deadline: int = moved + 3000
	var still: int = 0
	while (still < 4 or Time.get_ticks_msec() - moved < 200) and Time.get_ticks_msec() < deadline:
		await tree.process_frame
		still += 1
		if cam.global_transform != last:
			last = cam.global_transform
			moved = Time.get_ticks_msec()
			still = 0
	return _state_3d(cam)


## The View menu items to press for params.view and params.node: {steps, projection} or an error.
## A node to focus on is selected here.
func _plan_3d(p: Dictionary) -> Variant:
	var steps: Array[String] = []
	var projection: String = ""
	if p.get("view") != null:
		var view: String = str(p.view).to_lower()
		if view in ["orthogonal", "perspective"]:
			projection = view
		elif VIEW_ITEMS.has(view) and not view in ["focus", "switch"]:
			steps.append(view)
		else:
			var message: String = (
				'Unknown view "%s"; use top, bottom, left, right, front, rear, orthogonal or perspective.'
				% view
			)
			return ctx.err(message)
	if p.get("node") != null:
		var n: Variant = ctx.target_node(p)
		if ctx.is_err(n):
			return n
		if not n is Node3D:
			return ctx.err(
				(
					"%s is a %s; the 3D camera focuses on Node3D nodes."
					% [p.node, (n as Node).get_class()]
				)
			)
		var selection: EditorSelection = EditorInterface.get_selection()
		selection.clear()
		selection.add_node(n)
		steps.append("focus")
	return {"steps": steps, "projection": projection}


## Presses each step a frame apart, then switches projection if it differs. Returns null or an
## error.
func _press_3d(host: Node, cam: Camera3D, steps: Array[String], projection: String) -> Variant:
	var tree: SceneTree = ctx.plugin.get_tree()
	for step: String in steps:
		var error: String = _press(host, step)
		if not error.is_empty():
			return ctx.err(error)
		await tree.process_frame
	if not projection.is_empty():
		if (cam.projection == Camera3D.PROJECTION_ORTHOGONAL) != (projection == "orthogonal"):
			var error: String = _press(host, "switch")
			if not error.is_empty():
				return ctx.err(error)
	return null


func _state_3d(cam: Camera3D) -> Dictionary:
	var ortho: bool = cam.projection == Camera3D.PROJECTION_ORTHOGONAL
	var xf: Transform3D = cam.global_transform
	var snapped: Transform3D = Transform3D(
		Basis(
			xf.basis.x.snappedf(0.0001), xf.basis.y.snappedf(0.0001), xf.basis.z.snappedf(0.0001)
		),
		xf.origin.snappedf(0.001)
	)
	var result: Dictionary = {"target": "3d", "transform": ctx.out(snapped), "orthogonal": ortho}
	if ortho:
		result.size = snappedf(cam.size, 0.001)
	else:
		result.fov = snappedf(cam.fov, 0.01)
	return result


## Activates an item of the 3D viewport's View menu; returns an error message or "".
func _press(host: Node, item: String) -> String:
	var spec: Array = VIEW_ITEMS[item]
	var wanted: Shortcut = null
	var settings: EditorSettings = EditorInterface.get_editor_settings()
	if settings.has_method("get_shortcut"):
		wanted = settings.call("get_shortcut", spec[0])
	for menu: PopupMenu in host.find_children("*", "PopupMenu", true, false):
		for i: int in menu.item_count:
			var shortcut: Shortcut = menu.get_item_shortcut(i)
			var hit: bool = (
				shortcut != null and shortcut == wanted
				if wanted != null
				else menu.get_item_text(i) == spec[1]
			)
			if hit:
				menu.id_pressed.emit(menu.get_item_id(i))
				return ""
	return 'The 3D View menu has no "%s" item in this Godot version.' % spec[1]


func _find(under: Node, cls: String) -> Node:
	var found: Array[Node] = under.find_children("*", cls, true, false)
	return found[0] if not found.is_empty() else null
