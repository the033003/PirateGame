extends SceneTree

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
	var boat = yard.boat
	boat.throttle = 1.
	boat.linear_velocity = -boat.basis.z*9.
	pawn.face_heading(boat.rotation.y)
	pawn.teleport_to(boat.to_global(Vector3(0,.12,-1.55)))
	for i in 22: await physics_frame
	Input.action_press("move_forward")
	Input.action_press("jump")
	var hit_mast := false
	var impact_z := 0.
	for i in 56:
		await physics_frame
		if i==1: Input.action_release("jump")
		if i==14: Input.action_release("move_forward")
		if not hit_mast and pawn.is_on_wall() and not pawn.grounded:
			hit_mast = true
			impact_z = boat.to_local(pawn.position).z
	check(hit_mast,"Hit mast in midair")
	check(pawn.grounded,"Landed on moving deck")
	var drift: float = boat.to_local(pawn.position).z-impact_z
	check(absf(drift)<.35,"Stay beside mast after contact (drift %.3f m)"%drift)
	Input.action_press("move_forward")
	for i in 30: await physics_frame
	check(pawn.is_on_wall() and pawn.grounded,"Pressed against mast before jump")
	impact_z = boat.to_local(pawn.position).z
	Input.action_press("jump")
	for i in 6: await physics_frame
	check(not pawn.grounded,"Jump while touching mast")
	Input.action_release("jump")
	Input.action_release("move_forward")
	for i in 55: await physics_frame
	drift = boat.to_local(pawn.position).z-impact_z
	check(pawn.grounded and absf(drift)<.35,"Keep momentum from takeoff (drift %.3f m)"%drift)
	quit(0 if ok else 1)
