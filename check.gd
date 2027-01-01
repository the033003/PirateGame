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
		for shot in [Vector3(-68,9,84),Vector3(86,6.6,112)]:
			cam.position = shot
			cam.look_at(Vector3(-108,13,59) if index==5 else Vector3(108,10,77))
			for frame in 6:
				await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("user://view%d.png"%(index+1))
			index+=1
	ok = await check_collision(player,scene.active[home]) and ok
	player.velocity = Vector3.ZERO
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
		ok = ok and data.spawn.y>1.7 and check_shells(data)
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
	var blocks := 0
	var cells: Array[Vector2i] = []
	for x in range(-4,5):
		for y in [-3,2,7]:
			cells.append(Vector2i(x,y))
	for attempt in 2:
		for c in cells:
			var data := preload("res://island.gd").new()
			data.generate(hash(Vector3i(c.x,scene.world_seed,c.y)),false)
			var signature := hash([data.heights,data.trees,data.stones,data.bushes,data.canopies,data.tufts,data.offset,data.geology.vertices,data.geology.indices])
			if attempt==0:
				blocks += data.stones.size()
				if not check_shells(data):
					printerr("Shell failure at ",c)
					return false
				if signatures.values().has(signature):
					return false
				signatures[c] = signature
				styles[data.style] = styles.get(data.style,0)+1
			elif signatures[c]!=signature:
				return false
			await process_frame
		cells.reverse()
	print("Closed grounded blocks ",blocks)
	print("Reproducible cells ",signatures.size()," style counts ",styles)
	return styles.size()==6

const Island := preload("res://island.gd")

func check_shells(data: Island) -> bool:
	var geo := data.geology
	var cursor := 0
	if geo.blocks.size()!=data.stones.size():
		return false
	for block in geo.blocks.size():
		var lo := geo.blocks[block]
		var hi := geo.blocks[block+1] if block+1<geo.blocks.size() else geo.vertices.size()
		var anchor := data.stones[block].origin
		var foot := geo.vertices[hi-2]
		var cap := geo.vertices[hi-1]
		var scale := data.stones[block].basis.get_scale()
		var reach := maxf(scale.x,scale.z)*1.6
		if Vector2(anchor.x-data.spawn.x,anchor.z-data.spawn.z).length()<=reach+3.:
			return false
		if foot.y>=anchor.y or cap.y<=anchor.y:
			return false
		var p := Vector2i((Vector2(anchor.x,anchor.z)/data.STEP).round())+Vector2i.ONE*((data.N-1)>>1)
		if not is_equal_approx(data.heights[p.y*data.N+p.x],anchor.y):
			return false
		for i in range(lo,hi):
			var v := geo.vertices[i]
			if Vector2(v.x-anchor.x,v.z-anchor.z).length()>reach:
				return false
			if v.y==foot.y:
				var corner := Vector2i((Vector2(v.x,v.z)/data.STEP).floor())+Vector2i.ONE*((data.N-1)>>1)
				var sample_index := corner.y*data.N+corner.x
				for offset in [0,1,data.N,data.N+1]:
					if data.heights[sample_index+offset]<=foot.y:
						return false
		var edges := {}
		var volume := 0.
		var count := 0
		while cursor<geo.indices.size() and geo.indices[cursor]<hi:
			var a := geo.vertices[geo.indices[cursor]]-anchor
			var b := geo.vertices[geo.indices[cursor+1]]-anchor
			var c := geo.vertices[geo.indices[cursor+2]]-anchor
			if (b-a).cross(c-a).length_squared()<1e-15:
				return false
			volume += a.dot(c.cross(b))
			for j in 3:
				var v := geo.indices[cursor+j]
				var u := geo.indices[cursor+(j+1)%3]
				var edge := Vector2i(v,u)
				if v<lo or v>=hi or edges.has(edge):
					return false
				edges[edge] = true
			count+=1
			cursor+=3
		# Closed, consistently wound sphere topology for each independent block.
		if volume<=0. or hi-lo-count/2!=2:
			return false
		for edge in edges:
			if not edges.has(Vector2i(edge.y,edge.x)):
				return false
	return cursor==geo.indices.size()

func check_collision(player: CharacterBody3D, land: Node3D) -> bool:
	var body := land.get_node_or_null("RockFaces/RockCollision") as StaticBody3D
	if not body:
		return false
	var space := player.get_world_3d().direct_space_state
	var points: PackedVector3Array = land.get_node("RockFaces").mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var beach := Vector3.ZERO
	var wall := false
	for p in points:
		if beach!=Vector3.ZERO and wall:
			break
		if beach==Vector3.ZERO and p.y>1.6 and p.y<2.9:
			var ray := PhysicsRayQueryParameters3D.create(p+Vector3.UP*3.,p-Vector3.UP)
			var hit := space.intersect_ray(ray)
			if hit.get("collider")==body and hit.normal.y>.9 and hit.position.y<3.:
				beach = hit.position
		if not wall and p.y>6.:
			var direction := Vector3(p.x,0,p.z).normalized()
			var collision := KinematicCollision3D.new()
			var start := Transform3D(Basis.IDENTITY,p+direction*5.)
			if player.test_move(start,-direction*6.,collision) and collision.get_collider()==body:
				wall = absf(collision.get_normal().y)<.5 and collision.get_travel().length()>.3
	if beach==Vector3.ZERO or not wall:
		printerr("Missing beach or cliff contact ",beach," ",wall)
		return false
	player.position = beach+Vector3.UP*1.5
	player.velocity = Vector3.ZERO
	for tick in 80:
		await physics_frame
		if player.is_on_floor():
			for i in player.get_slide_collision_count():
				if player.get_slide_collision(i).get_collider()==body:
					print("Player landed on beach rock ",player.position," and cliff blocked capsule")
					return true
	printerr("No player landing on ",beach)
	return false
