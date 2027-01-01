extends SceneTree
# Start one host and three clients, each in a different process.
const PORT := 29472

func _initialize() -> void:
	run.call_deferred()

func until_true(predicate: Callable, label: String) -> void:
	for i in 1800:
		if predicate.call():
			print("PASS ",label)
			return
		await physics_frame
	printerr("Timeout ",label)
	quit(1)
	await tree_changed

func run() -> void:
	var world := preload("res://main.tscn").instantiate()
	root.add_child(world)
	var crew=world.crew
	var me=crew.me
	await until_true(func():return world.spawned and me.is_on_floor(),"landing")
	if OS.get_cmdline_user_args().has("host"):
		if crew.host(PORT)!=OK:
			quit(1)
			return
		print("LISTENING")
		await until_true(func():return crew.remotes.size()==3,"three clients")
		var home: Vector3 = world.landing
		var away := Vector2i(6,-6)
		me.teleport_to(Vector3(away.x*world.SPACING+245,1,away.y*world.SPACING+245))
		await until_true(func():return world.focus==away and world.active.has(away) and world.active.has(Vector2i.ZERO),"separate cells")
		for i in 120: await physics_frame
		if absf(crew.ocean.bed_height(Vector2(home.x,home.z))-home.y)>.2:
			printerr("Remote shoreline lost")
			quit(1)
			return
		for pawn in crew.remotes.values():
			if not pawn.grounded or pawn.position.distance_to(home)>3.:
				printerr("Remote player lost floor ",pawn.position)
				quit(1)
				return
		print("PASS remote ground, water, camera ",me.camera.current)
		me.reset_to_spawn()
		for i in 100: await physics_frame
		crew._offline()
	else:
		if crew.join("127.0.0.1",PORT)!=OK:
			quit(1)
			return
		await until_true(func():return crew.admitted and crew.remotes.size()==3 and me.camera.current,"four crew with own camera")
		await until_true(func():return crew.remotes.has(1) and crew.remotes[1].position.length()>3000,"distant host")
		await until_true(func():return crew.remotes.has(1) and crew.remotes[1].position.distance_to(world.landing)<1.,"host returned")
		await until_true(func():return crew.role==crew.SOLO and crew.remotes.is_empty(),"host left")
	print("PASS party")
	quit()
