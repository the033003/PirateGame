extends SceneTree

const Ship = preload("res://ship.gd")

func _initialize():
	bake.call_deferred()

func bake():
	var view := SubViewport.new()
	view.size = Vector2i(768,576)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.transparent_bg = true
	view.msaa_3d = Viewport.MSAA_4X
	root.add_child(view)
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("ffeada")
	env.ambient_light_energy = .85
	var camera := Camera3D.new()
	camera.environment = env
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	view.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50,-30,0)
	sun.light_energy = 1.8
	sun.shadow_enabled = true
	view.add_child(sun)
	var atlas := Image.create(1152,864,false,Image.FORMAT_RGBA8)
	for i in Ship.NAMES.size():
		var piece := Ship.model(i)
		if i==Ship.MAST:
			piece.add_child(Ship.model(i,false,true))
		view.add_child(piece)
		var box := piece.get_aabb()
		var angle := Vector3(.58,.52,1.)
		if i==Ship.MAST: angle = Vector3(.27,.18,1.)
		if i==Ship.HULL: angle = Vector3(.54,.47,-1.)
		if i==Ship.FLOOR: angle = Vector3(.53,1.,.69)
		if i in [Ship.NET,Ship.WHEEL]: angle = Vector3(.36,.19,1.)
		camera.position = box.get_center()+angle*18.
		camera.look_at(box.get_center())
		var bounds := camera.global_transform.affine_inverse()*box
		camera.size = maxf(bounds.size.y,bounds.size.x*.75)*1.09
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var img := view.get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		img.resize(384,288,Image.INTERPOLATE_LANCZOS)
		atlas.blit_rect(img,Rect2i(0,0,384,288),Vector2i(i%3*384,i/3*288))
		piece.free()
	atlas.save_png("res://art/ship/plans.png")
	quit()
