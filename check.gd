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
		if player.is_on_floor() and scene.active.size()>=2 and scene.jobs.is_empty() and scene.pending.is_empty():
			break
	print("Spawn ",player.position," floor=",player.is_on_floor()," islands=",scene.active.size())
	var ok: bool = player.is_on_floor() and scene.active.size()>=2 and scene.jobs.is_empty() and scene.pending.is_empty()
	if not ok:
		quit(1)
		return
	var home := Vector2i.ZERO
	# Check the island perimeter, open water and both sides of a cell seam.
	var space = player.get_world_3d().direct_space_state
	for x in [Island.HALF_SIZE,350.,394.9,395.1]:
		var point := Vector3(x,0,0)
		var hit = space.intersect_ray(PhysicsRayQueryParameters3D.create(point,point+Vector3.DOWN*70,1))
		if hit.is_empty() or absf(hit.position.y-Island.FLOOR_Y)>.01:
			printerr("Missing seabed at ",point)
			ok = false
	var original: PackedFloat32Array = scene.active[home].get_child(0).get_child(0).shape.map_data
	if DisplayServer.get_name()!="headless":
		scene.banner.hide()
		var cam := Camera3D.new()
		root.add_child(cam)
		cam.current = true
		var index := 0
		for pos in [Vector3(156,94,205),Vector3(-60,9,165),player.camera.global_position,Vector3(109,3.2,108),Vector3(109,3.2,108)]:
			cam.position = pos
			if index>=3:
				player.ocean.wave_clock = 2.9 if index==3 else 7.6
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
	var loot = scene.crew.loot
	var gathered: String = loot.cells[home][0]
	var untouched: String = loot.cells[home][1]
	player.position = loot.ground[gathered].pos
	loot.take(gathered)
	ok = ok and loot.collected.has(gathered)
	for cell in [Vector2i(6,-6),home]:
		player.position = Vector3(cell.x*scene.SPACING,125,cell.y*scene.SPACING)
		for frame in 1200:
			await physics_frame
			if scene.active.has(cell):
				break
		ok = ok and scene.active.has(cell) and scene.active.size()<=25
		if cell!=home:
			ok = ok and not scene.active.has(home)
			ok = ok and not loot.ground.has(untouched)
	if scene.active.has(home):
		ok = ok and not loot.ground.has(gathered) and loot.ground.has(untouched)
		var restored: PackedFloat32Array = scene.active[home].get_child(0).get_child(0).shape.map_data
		ok = ok and restored==original
	print("Travel and regeneration ",ok)
	for seed_value in [0,1,42,7331,-705]:
		var data := preload("res://island.gd").new()
		data.generate(hash(Vector3i(0,seed_value,0)),true)
		ok = ok and data.spawn.y>1.7 and check_shells(data)
		ok = ok and check_shelf(data)
	if DisplayServer.get_name()=="headless":
		ok = await check_archipelago(scene) and ok
		ok = await check_seeds(scene,player,original) and ok
	ok = check_layout(scene) and ok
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
				if not check_shelf(data):
					printerr("Shelf failure at ",c)
					return false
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

func check_shelf(data: Island) -> bool:
	var h := data.heights
	var end := h.size()-1
	for j in Island.N:
		for k in [j,end-j,j*Island.N,end-j*Island.N]:
			if h[k]>Island.FLOOR_Y:
				return false
	# A shallow sample should never drop more than a metre per metre.
	for i in range(Island.N,h.size()-Island.N):
		if h[i]<-5. or h[i]>0.:
			continue
		var low := minf(minf(h[i-1],h[i+1]),minf(h[i-Island.N],h[i+Island.N]))
		if h[i]-low>Island.STEP:
			printerr("Shallow drop ",h[i]-low," at ",i)
			return false
	return true

func check_shells(data: Island) -> bool:
	var geo := data.geology
	var cursor := 0
	if geo.blocks.size()!=data.stones.size():
		return false
	var loose_faces := 0
	for block in geo.blocks.size():
		var lo := geo.blocks[block]
		var hi := geo.blocks[block+1] if block+1<geo.blocks.size() else geo.vertices.size()
		var anchor := data.stones[block].origin
		var foot := geo.vertices[hi-2]
		var cap := geo.vertices[hi-1]
		var scale := data.stones[block].basis.get_scale()
		var small := maxf(scale.x,maxf(scale.y,scale.z))<=geo.SMALL_RADIUS
		if geo.loose.has(block)!=small:
			return false
		if small:
			var shell: Array = geo.loose[block]
			if shell[Mesh.ARRAY_VERTEX]!=geo.vertices.slice(lo,hi):
				return false
			loose_faces+=shell[Mesh.ARRAY_INDEX].size()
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
	return cursor==geo.indices.size() and loose_faces+geo.fixed_indices.size()==cursor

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

func check_seeds(scene: Node, player: CharacterBody3D, original: PackedFloat32Array) -> bool:
	var initial: int = scene.world_seed
	var key := InputEventKey.new()
	key.keycode = KEY_F6
	key.pressed = true
	var seen := {}
	for step in [1,1,1,1,1,1,-1,-1,-1,-1,-1,-1]:
		key.keycode = KEY_N if seen.size()%2==1 else KEY_F6
		key.shift_pressed = step<0
		var expected: int = scene.world_seed+step
		scene._unhandled_input(key)
		for frame in 600:
			await physics_frame
			if scene.spawned and player.is_on_floor():
				break
		if not scene.spawned or scene.world_seed!=expected or player.is_flying() or not player.is_on_floor() or player.position.y<1.8:
			printerr("Landing failure ",expected," at ",player.position)
			return false
		var current: PackedFloat32Array = scene.active[Vector2i.ZERO].get_child(0).get_child(0).shape.map_data
		if seen.has(expected) and seen[expected]!=hash(current):
			return false
		seen[expected]=hash(current)
		if expected==initial and current!=original:
			return false
	for number in [0,-1,922,initial]:
		scene.start_seed(number)
	for frame in 600:
		await physics_frame
		if scene.spawned and player.is_on_floor():
			break
	print("Dry N/F6 landings, reverse travel and rapid reload ",seen.size()," seeds")
	return scene.spawned and scene.world_seed==initial and player.position.y>1.8 and player.is_on_floor()

func check_layout(scene: Node) -> bool:
	var total := 0
	var groups := 0
	var layout := preload("res://archipelago.gd")
	for x in range(-8,9):
		for z in range(-8,9):
			var hub := Vector2i(x*3,z*3)
			var islands := 0
			for dx in range(-1,2):
				for dz in range(-1,2):
					var c := hub+Vector2i(dx,dz)
					if layout.anchor(c)!=hub:
						return false
					if layout.occupied(c,scene.world_seed):
						islands+=1
						for extent in [-121.,121.]:
							var delta: Vector3 = layout.center(c,Vector3(extent,0,extent))-Vector3(c.x,0,c.y)*scene.SPACING
							if maxf(absf(delta.x),absf(delta.z))+Island.HALF_SIZE>=scene.SPACING*.5:
								return false
			if islands<2 or islands>4:
				return false
			groups+=1
			total+=islands
	print("Archipelagos ",groups," islands ",total," empty cells ",groups*9-total)
	return true
