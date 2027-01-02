@tool
extends RefCounted
## Animation pose capture.

const McpContext := preload("res://addons/godot_mcp/core/context.gd")


## Poses the scene at `time` and returns a PNG of it; the pose is reverted afterwards.
static func seek(ctx: McpContext, p: Dictionary, t: Dictionary) -> Variant:
	var player: AnimationPlayer = t.player
	var anim: Animation = t.anim
	var base: Node = player.get_node_or_null(player.root_node)
	var saved: Array = []
	for i: int in anim.get_track_count():
		var path: NodePath = anim.track_get_path(i)
		var n: Node = (
			base.get_node_or_null(NodePath(str(path).get_slice(":", 0))) if base != null else null
		)
		if n == null:
			continue
		var prop: String = str(path.get_concatenated_subnames())
		match anim.track_get_type(i):
			Animation.TYPE_POSITION_3D:
				prop = "position"
			Animation.TYPE_ROTATION_3D:
				prop = "quaternion"
			Animation.TYPE_SCALE_3D:
				prop = "scale"
		if not prop.is_empty() and anim.track_get_type(i) != Animation.TYPE_METHOD:
			saved.append([n, prop, n.get_indexed(NodePath(prop))])
	# Godot 4.4 returns String here, newer versions return StringName.
	var previous: StringName = StringName(player.assigned_animation)
	player.assigned_animation = p.animation
	player.seek(float(p.get("time", 0.0)), true)
	var root: Node = EditorInterface.get_edited_scene_root()
	var image: Image
	if root is Node3D:
		EditorInterface.set_main_screen_editor("3D")
		await ctx.drawn_frame()
		await ctx.drawn_frame()
		image = EditorInterface.get_editor_viewport_3d(0).get_texture().get_image()
	else:
		image = await _capture_2d(ctx)
	for s: Array in saved:
		s[0].set_indexed(NodePath(s[1]), s[2])
	player.assigned_animation = previous
	return {
		"png": Marshalls.raw_to_base64(image.save_png_to_buffer()),
		"width": image.get_width(),
		"height": image.get_height(),
	}


## Renders the edited 2D world from the origin at the project's window size.
static func _capture_2d(ctx: McpContext) -> Image:
	EditorInterface.set_main_screen_editor("2D")
	var source: SubViewport = EditorInterface.get_editor_viewport_2d()
	var vp: SubViewport = SubViewport.new()
	vp.size = Vector2i(
		int(ProjectSettings.get_setting("display/window/size/viewport_width", 1152)),
		int(ProjectSettings.get_setting("display/window/size/viewport_height", 648))
	)
	vp.world_2d = source.world_2d
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	EditorInterface.get_base_control().add_child(vp)
	await ctx.drawn_frame()
	await ctx.drawn_frame()
	var image: Image = vp.get_texture().get_image()
	vp.queue_free()
	return image
