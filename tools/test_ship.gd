extends SceneTree

const Ship = preload("res://ship.gd")
var ok := true
func check(test: bool,title: String):
	print(title," ",test)
	ok = ok and test

func _initialize():
	run.call_deferred()

func run():
	var scene = preload("res://main.tscn").instantiate()
	root.add_child(scene)
	var yard = scene.yard
	var pawn = scene.get_node("Player")
	for i in 1200:
		await physics_frame
		if scene.spawned and pawn.is_on_floor():
			break
	pawn.face_heading(PI)
	pawn.camera_pivot.rotation.x = -.55
	yard.building = true
	for i in 5: await physics_frame
	check(yard.permitted,"Floor ghost")
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://build/ghost.png")
	yard.place()
	var boat = yard.boat
	if not boat:
		quit(1)
		return
	pawn.camera.look_at(boat.to_global(Vector3(1.27,0,0)))
	await physics_frame
	await physics_frame
	check(yard.permitted and yard.cell==Vector3i.RIGHT,"Snap to right")
	yard.place()
	check(boat.probes.size()==8,"Two tile raft")
	yard.select(Ship.HULL)
	yard.fill = true
	pawn.camera.look_at(boat.to_global(Vector3(0,0,-1.12)))
	await physics_frame
	await physics_frame
	yard.place()
	check(boat.edges.size()==2,"Fit a full row of hull panels")
	yard.undo()
	check(boat.edges.is_empty(),"Undo filled row")
	yard.undo()
	yard.select(Ship.POST)
	pawn.camera.look_at(boat.position)
	await physics_frame
	await physics_frame
	yard.place()
	yard.select(Ship.FLOOR)
	pawn.camera.look_at(boat.to_global(Vector3(0,1.86,0)))
	await physics_frame
	await physics_frame
	yard.place()
	check(boat.decks.has(Vector3i.UP),"Snap deck to post")
	yard.undo()
	yard.undo()
	yard.building = false
	pawn.camera.rotation = Vector3.ZERO
	pawn.teleport_to(boat.position+Vector3.UP*.8)
	for i in 35: await physics_frame
	check(pawn.grounded,"Landed on deck")
	Input.action_press("jump")
	await physics_frame
	await physics_frame
	Input.action_release("jump")
	check(pawn.velocity.y>4,"Jump from deck")
	for i in 54: await physics_frame

	for i in 600:
		if not boat.freeze:
			break
		yard.push(Vector3.BACK*.05)
		await physics_frame
	print("Launched ",boat.position," rider ",boat.to_local(pawn.position))
	check(not boat.freeze,"Launch")
	for i in 120: await physics_frame
	print("Raft ",boat.position," rider ",boat.to_local(pawn.position))
	check(pawn.grounded and boat.to_local(pawn.position).length()<1.3,"Moving raft carries rider")
	boat.freeze = true
	boat.transform = Transform3D(Basis.IDENTITY,Vector3(96,.35,172))
	pawn.face_heading(0)
	pawn.teleport_to(boat.position+Vector3(0,-1.4,1.78))
	for i in 12: await physics_frame
	check(pawn.swimming and pawn.deck_in_reach,"Within swimming reach")
	Input.action_press("move_forward")
	Input.action_press("jump")
	for i in 3: await physics_frame
	Input.action_release("jump")
	for i in 40: await physics_frame
	Input.action_release("move_forward")
	for i in 25: await physics_frame
	check(pawn.grounded and boat.to_local(pawn.position).length()<1.3,"Swim and jump aboard")
	for z in range(-5,6):
		for x in range(-2,3):
			var cell := Vector3i(x,0,z)
			if cell!=Vector3i.ZERO:
				boat.install(cell,Ship.FLOOR,0)
			for side in 4:
				var n: Vector3i = cell+Ship.DIR[side]
				if abs(n.x)>2 or abs(n.z)>5:
					boat.install(cell,Ship.HULL,side)
	boat.install(Vector3i.ZERO,Ship.STAIRS,0)
	check(boat.allows(Vector3i(0,1,-1),Ship.FLOOR,0),"Stair landing")
	for z in range(-1,-6,-1):
		for x in range(-2,3):
			boat.install(Vector3i(x,1,z),Ship.FLOOR,0)
	boat.install(Vector3i(0,1,-3),Ship.MAST,0)
	var chart = scene.crew.inventory.chart
	check(chart.helms(boat).is_empty(),"No marker without a helm")
	boat.install(Vector3i(0,0,4),Ship.WHEEL,0)
	check(chart.helms(boat).size()==1,"Installed helm on map")
	check(boat.sealed and boat.sails==1,"Two decks and closed perimeter")
	pawn.face_heading(0)
	pawn.teleport_to(boat.to_global(Vector3(0,.1,2)))
	for i in 15: await physics_frame
	Input.action_press("move_forward")
	for i in 160:
		await physics_frame
		if pawn.position.z<boat.position.z-2: break
	Input.action_release("move_forward")
	print("Stairs ",boat.to_local(pawn.position))
	check(boat.to_local(pawn.position).y>2.3,"Climb stairs")
	boat.freeze = false
	boat.linear_velocity = Vector3.ZERO
	boat.angular_velocity = Vector3.ZERO
	boat.throttle = 1
	for i in 150: await physics_frame
	print("Ship ",boat.position," ",boat.linear_velocity," rider ",boat.to_local(pawn.position))
	check(boat.linear_velocity.z<-.1 and boat.basis.y.y>.9 and pawn.grounded,"Sailing")
	var helm: Vector3 = boat.to_global(Ship.point(Vector3i(0,0,4)))
	check(chart.helms(boat)[0].is_equal_approx(Vector2(helm.x,helm.z)),"Marker follows moving helm")
	Input.action_press("move_forward")
	for i in 70: await physics_frame
	var start: Vector3 = boat.to_local(pawn.position)
	var mast := Ship.point(Vector3i(0,1,-3))
	check(pawn.grounded and start.distance_to(mast)<.75,"Walking into moving mast")
	Input.action_press("jump")
	var peak := 0.
	var lag := 0.
	for i in 55:
		await physics_frame
		if i==5:
			Input.action_release("jump")
			Input.action_release("move_forward")
		var local: Vector3 = boat.to_local(pawn.position)
		peak = maxf(peak,local.y-start.y)
		lag = maxf(lag,local.z-start.z)
	check(peak>.5 and lag<.55 and pawn.grounded,"Jump against mast, peak %.2f m drift %.2f m"%[peak,lag])
	quit(0 if ok else 1)
