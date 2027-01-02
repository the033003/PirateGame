@tool
extends RefCounted

const McpContext := preload("res://addons/godot_mcp/core/context.gd")
const McpFrame := preload("res://addons/godot_mcp/runtime/handlers/capture/frame.gd")
const OUT := "res://.godot/mcp/out"

var ctx: McpContext


func methods() -> Dictionary:
	return {"resource.preview": preview}


func preview(p: Dictionary) -> Variant:
	var path: String = str(p.path)
	if not ResourceLoader.exists(path):
		return ctx.err("No resource at %s; check the path and imports." % path)
	var resource: Resource = load(path)
	var size: int = int(p.get("max_size", 512))
	var image: Image
	if resource is Texture2D:
		image = (resource as Texture2D).get_image()
	elif not (resource is PackedScene or resource is Mesh or resource is Material):
		return ctx.err("No preview for %s; choose a texture, mesh, 3D material or scene." % path)
	elif DisplayServer.get_name() == "headless":
		return ctx.err("Start a visible editor for mesh, material and scene previews.")
	else:
		var model: Node
		if resource is PackedScene:
			model = (resource as PackedScene).instantiate()
		elif resource is Mesh or resource is Material:
			var mesh: MeshInstance3D = MeshInstance3D.new()
			if resource is Mesh:
				mesh.mesh = resource
			else:
				mesh.mesh = SphereMesh.new()
				mesh.material_override = resource
			model = mesh
		if model == null:
			return ctx.err("Choose a texture, mesh, 3D material or scene.")
		var view: SubViewport = SubViewport.new()
		view.world_2d = World2D.new()
		view.own_world_3d = true
		view.size = Vector2i(size, size)
		view.transparent_bg = true
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		model.process_mode = Node.PROCESS_MODE_DISABLED
		view.add_child(model)
		ctx.plugin.add_child(view)
		await ctx.plugin.get_tree().process_frame
		var issue: String = _frame(view, model)
		if issue.is_empty():
			await ctx.drawn_frame()
			await ctx.drawn_frame()
			image = view.get_texture().get_image()
		view.free()
		if not issue.is_empty():
			return ctx.err(issue)
	if image == null or image.is_empty():
		return ctx.err("No preview pixels for %s; check its import." % path)
	if image.is_compressed() and image.decompress() != OK:
		return ctx.err("Cannot decompress %s; check the texture import format." % path)
	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)
	var scale: float = float(size) / maxi(image.get_width(), image.get_height())
	if scale < 1:
		image.resize(
			maxi(1, roundi(image.get_width() * scale)), maxi(1, roundi(image.get_height() * scale))
		)
	DirAccess.make_dir_recursive_absolute(OUT)
	var file: String = str(p.get("output", "%s/preview-%d.png" % [OUT, Time.get_ticks_usec()]))
	if image.save_png(file) != OK:
		return ctx.err("Cannot save the preview; check permissions on %s." % OUT)
	return {"path": file, "width": image.get_width(), "height": image.get_height()}


func _frame(view: SubViewport, model: Node) -> String:
	if model is Node3D:
		var box: AABB = McpFrame.bounds_3d(model)
		if box.size == Vector3.ZERO:
			return "No visible geometry; choose a scene with meshes."
		var radius: float = maxf(box.size.length() * 0.5, 0.001)
		var camera: Camera3D = Camera3D.new()
		camera.fov = 40
		camera.near = radius * 0.1
		camera.far = radius * 10
		view.add_child(camera)
		var offset: Vector3 = Vector3(1, 0.7, 2).normalized() * radius * 3.2
		camera.look_at_from_position(box.get_center() + offset, box.get_center())
		camera.make_current()
		var light: DirectionalLight3D = DirectionalLight3D.new()
		light.rotation_degrees = Vector3(-35, -25, 0)
		view.add_child(light)
		var environment: Environment = Environment.new()
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_color = Color(0.45, 0.45, 0.45)
		camera.environment = environment
	elif model is CanvasItem:
		var rect: Rect2 = McpFrame.bounds_2d(model)
		if not rect.has_area():
			return "No visible bounds; choose a scene with sprites or controls."
		var zoom: float = float(view.size.x) * 0.9 / maxf(rect.size.x, rect.size.y)
		var origin: Vector2 = Vector2(view.size) * 0.5 - rect.get_center() * zoom
		view.canvas_transform = Transform2D(0.0, Vector2.ONE * zoom, 0.0, origin)
	else:
		return "Choose a scene rooted at a Node3D or CanvasItem."
	return ""
