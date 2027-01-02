extends SceneTree

const Ship := preload("res://ship.gd")
var ok := true
var camera := Camera3D.new()

func _initialize():
	run.call_deferred()

func check(condition: bool,label: String):
	print("PASS " if condition else "FAIL ",label)
	ok = ok and condition

func shot(label: String,eye: Vector3,target: Vector3):
	if DisplayServer.get_name()=="headless":
		return
	camera.position = eye
	camera.look_at(target)
	for frame in 4:
		await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("res://.godot/"+label+".png")

func run():
	var scene = preload("res://main.tscn").instantiate()
	root.add_child(scene)
	for i in 900:
		await physics_frame
		if scene.spawned:
			break
	var bag = scene.crew.inventory
	scene.crew.open_inventory()
	bag.page = bag.BUILD
	for pressed in [true,false]:
		var click := InputEventMouseButton.new()
		click.position = bag.card_rect(Ship.TALL_MAST).get_center()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		root.push_input(click,true)
	check(scene.yard.building and scene.yard.tool==Ship.TALL_MAST,"Build selects tall mast")
	scene.yard.stow()
	scene.banner.hide()
	scene.crew.info.hide()
	var player = scene.crew.me
	player.set_flying(true)
	player.position = Vector3(350,28,300)
	root.add_child(camera)
	camera.current = true
	var boat := Ship.new()
	boat.ocean = scene.get_node("Ocean")
	scene.yard.add_child(boat)
	scene.yard.boat = boat
	boat.position = Vector3(350,0,320)
	boat.install(Vector3i.ZERO,Ship.FLOOR,0)
	var small_beam := boat.half_beam
	var short_life := boat.wake_lifetime
	boat.update_wake(.1)
	check(not boat.wake_active,"Dry or frozen boats leave no wake")
	boat.install(Vector3i.ZERO,Ship.HULL,3)
	var mount := boat.mount_for(boat.pieces.back(),Vector3.ZERO)
	check(mount[0].x>1.3 and mount[0].x-.41<1.2,"Straight net ties reach over rail")
	boat.undo()
	for x in range(-2,3):
		for z in range(-4,5):
			var cell := Vector3i(x,0,z)
			if cell!=Vector3i.ZERO:
				boat.install(cell,Ship.FLOOR,0,false)
	boat.refresh()
	check(boat.half_beam>small_beam and boat.wake_lifetime>short_life,"Wide deck produces a larger wake")
	# The fourth deck clears a standard mast, but intersects the taller spar.
	boat.install(Vector3i.UP*4,Ship.FLOOR,0)
	check(boat.allows(Vector3i.ZERO,Ship.MAST,0) and not boat.allows(Vector3i.ZERO,Ship.TALL_MAST,0),"Height-specific overhead clearance")
	boat.undo()
	boat.fit_layer(0,{})
	check(boat.form!=null and boat.transom.z>4.5*Ship.STEP.z,"Wake starts at rounded stern")
	for part in boat.pieces:
		if part.kind!=Ship.HULL or part.cell!=Vector3i(2,0,0) or part.side!=3:
			continue
		mount = boat.mount_for(part,Vector3(7,1,0))
		boat.install_net(part.cell,part.side,mount[0],mount[1],5.,0)
		break
	check(boat.nets.size()==1,"Rounded ladder fitted")
	var ties := boat.net_pose(mount[0],mount[1],5.)
	var rim: Vector3 = mount[0]-mount[1]*.22-Vector3.UP*.03
	var local_rim := ties.affine_inverse()*rim
	check(absf(local_rim.x)<.032 and absf(local_rim.y)<.032 and absf(local_rim.z+.205)<.23,"Center lashing overlaps rounded cap")
	boat.install(Vector3i.ZERO,Ship.MAST,0)
	var regular := boat.cruise_speed
	boat.undo()
	boat.install(Vector3i.ZERO,Ship.TALL_MAST,0)
	var tall := boat.cruise_speed
	check(boat.sails==1 and tall>regular*1.3,"One tall mast %.2f m/s vs standard %.2f m/s" % [tall,regular])
	check(boat.canvas_panels[0].position.y>11. and boat.stays.mesh!=null,"Furled sail and standing rigging follow tall yard")
	check(not boat.form.clear_stay(Vector3(-4,8,-1),Vector3(4,8,-1),boat.last_masts),"Reject stay across tall sail")
	check(boat.form.clear_stay(Vector3(0,4,1),Vector3(0,11,.2),boat.last_masts),"Allow stay aft of rotating cloth")
	boat.install(Vector3i(0,0,2),Ship.MAST,0)
	check(boat.last_masts.size()==2 and boat.stays.mesh.get_surface_count()>0,"Mixed-height rigging builds on separate rail stations")
	boat.undo()
	boat.throttle = 1.
	check(boat.canvas_panels[0].position.y==0.,"Tall sail unfurls to full size")
	boat.settling = false
	boat.position = Vector3(350,1.25,320)
	await shot("net-detail",boat.to_global(mount[0]+Vector3(3.,1.35,2.)),boat.to_global(mount[0]+Vector3.DOWN*.58))
	await shot("tall-mast",boat.to_global(Vector3(23,12,-18)),boat.to_global(Vector3(0,5,0)))
	boat.freeze = false
	boat.linear_velocity = Vector3.FORWARD*tall*.75
	for i in 270:
		await physics_frame
		if i>115: boat.rudder = .48
	check(boat.spray_power>0. and boat.spray[0].emitting,"Bow spray at sailing speed")
	await shot("bow-spray",boat.to_global(Vector3(13,5,-22)),boat.to_global(Vector3(0,0,-11)))
	check(boat.wake_active and boat.wake_history.size()==15,"Sailing leaves a trail")
	var mat: ShaderMaterial = boat.ocean._get_shader_material()
	var bounds: Vector4 = mat.get_shader_parameter("wake_bounds")
	check(bounds.z>bounds.x,"Ocean receives wake bounds")
	await shot("ship-wake",boat.position+Vector3(-25,54,54),boat.position+Vector3(0,0,18))
	boat.freeze = true
	for i in 20: boat.update_wake(boat.wake_lifetime/15.)
	check(not boat.spray[0].emitting,"Spray shuts off when frozen")
	check(not boat.wake_active and mat.get_shader_parameter("wake_bounds")==Vector4.ZERO,"Wake dissipates after stopping")
	boat.queue_free()
	await process_frame
	var raft := Ship.new()
	raft.ocean = scene.get_node("Ocean")
	scene.yard.add_child(raft)
	scene.yard.boat = raft
	raft.position = Vector3(350,.1,345)
	for z in range(-1,2):
		raft.install(Vector3i(0,0,z),Ship.FLOOR,0)
	raft.install(Vector3i.ZERO,Ship.MAST,0)
	raft.throttle = 1.
	raft.freeze = false
	raft.linear_velocity = Vector3.FORWARD*7.
	for i in 135: await physics_frame
	check(raft.wake_active and raft.half_beam==small_beam,"Narrow sailing raft leaves a narrow wake")
	await shot("raft-wake",raft.position+Vector3(-10,24,24),raft.position+Vector3(0,0,10))
	quit(0 if ok else 1)
