extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var scene := preload("res://main.tscn").instantiate()
	root.add_child(scene)
	var player = scene.get_node("Player")
	player.set_process_unhandled_input(false)
	for i in 1200:
		await physics_frame
		if player.is_on_floor() and scene.active.size()>=9:
			break
	print("Spawn ",player.position," floor=",player.is_on_floor()," islands=",scene.active.size())
	var ok: bool = player.is_on_floor() and scene.active.size()>=9
	if not ok:
		quit(1)
		return
	var home := Vector2i.ZERO
	var original: PackedFloat32Array = scene.active[home].get_child(0).get_child(0).shape.map_data
	if DisplayServer.get_name()!="headless":
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.current = true
		var index := 0
		for pos in [Vector3(156,94,205),Vector3(-60,9,165),player.camera.global_position,Vector3(109,3.2,108),Vector3(109,3.2,108)]:
			cam.position = pos
			if index>=3:
				player.ocean.wave_clock = 2.0 if index==3 else 3.9
				cam.look_at(Vector3(99,0,116))
			elif index==2:
				cam.global_transform = player.camera.global_transform
			else:
				cam.look_at(Vector3(0,14,0))
			for i in 6:
				await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("user://view%d.png"%index)
			index+=1
		print(OS.get_user_data_dir())
		if "--profile-coast" in OS.get_cmdline_user_args():
			for frame in 60:
				await RenderingServer.frame_post_draw
			var start := Time.get_ticks_usec()
			for frame in 120:
				await RenderingServer.frame_post_draw
			print("Coastal view ",root.size," mean frame ms ",(Time.get_ticks_usec()-start)/120000.0)
			print("Draw calls ",RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		cam.position = Vector3(-54,5.5,72)
		cam.look_at(Vector3(-91,7,22))
		for frame in 8:
			await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("user://view5.png")
	player.position = Vector3(300,0,300)
	for frame in 180:
		await physics_frame
	var sea: float = player.ocean.get_wave_height(Vector2(300,300))
	print("Swimmer height relative to wave ",player.position.y-sea)
	ok = ok and absf(player.position.y-sea+1.0)<0.45
	player.set_flying(true)
	for cell in [Vector2i(7,-5),home]:
		player.position = Vector3(cell.x*scene.SPACING,125,cell.y*scene.SPACING)
		for frame in 1200:
			await physics_frame
			if scene.active.has(cell):
				break
		ok = ok and scene.active.has(cell) and scene.active.size()<=25
		if cell!=home:
			ok = ok and not scene.active.has(home)
	if scene.active.has(home):
		var restored: PackedFloat32Array = scene.active[home].get_child(0).get_child(0).shape.map_data
		ok = ok and restored==original
	print("Travel and regeneration ",ok)
	for seed_value in [0,1,42,7331,-705]:
		var data := preload("res://island.gd").new()
		data.generate(hash(Vector3i(0,seed_value,0)),true)
		ok = ok and data.spawn.y>1.7
		for j in data.N:
			var end := data.N*data.N-1
			for k in [j,end-j,j*data.N,end-j*data.N]:
				ok = ok and data.heights[k]<-40
	if DisplayServer.get_name()=="headless":
		ok = await check_archipelago(scene) and ok
	print("Combined checks passed ",ok)
	quit(0 if ok else 1)

# Compare remote cells in a different order, including their decoration streams.
func check_archipelago(scene: Node) -> bool:
	var signatures := {}
	var styles := {}
	var cells: Array[Vector2i] = []
	for x in range(-4,5):
		for y in [-3,2,7]:
			cells.append(Vector2i(x,y))
	for attempt in 2:
		for c in cells:
			var data := preload("res://island.gd").new()
			data.generate(hash(Vector3i(c.x,scene.world_seed,c.y)),false)
			var signature := hash([data.heights,data.trees,data.stones,data.bushes,data.canopies,data.tufts,data.offset])
			if attempt==0:
				if signatures.values().has(signature):
					return false
				signatures[c] = signature
				styles[data.style] = styles.get(data.style,0)+1
			elif signatures[c]!=signature:
				return false
			await process_frame
		cells.reverse()
	print("Reproducible cells ",signatures.size()," style counts ",styles)
	return styles.size()==6
