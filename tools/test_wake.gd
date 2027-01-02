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
	var boat = yard.boat
	if not boat:
		quit(1)
		return
	check(boat.sails==1 and boat.nets.size()==1 and not boat.freeze,"Starter rigged")
	check(boat.clearance_at(boat.position,boat.form)<0.,"Keel clear")
	var net: Dictionary = boat.nets.values()[0]
	var approach: Vector3 = net.anchor+net.normal*.6
	approach.y = -boat.position.y
	pawn.teleport_to(boat.to_global(approach))
	Input.action_press("move_forward")
	for i in 10: await physics_frame
	Input.action_release("move_forward")
	check(yard.climbing,"Board from the stern")
	for i in 135: await physics_frame
	Input.action_press("move_forward")
	for i in 30: await physics_frame
	Input.action_release("move_forward")
	for i in 10: await physics_frame
	print("Landing ",boat.to_local(pawn.position))
	check(pawn.on_ship_deck and pawn.grounded,"Reached deck")
	check(boat.wake.multimesh.visible_instance_count==0,"No idle spray")
	pawn.teleport_to(boat.to_global(Vector3(0,.1,3.55)))
	for i in 30: await physics_frame
	check(yard.toggle_helm(),"Take wheel")
	var start: float = boat.rotation.y
	boat.throttle = 1.
	for i in 190: await physics_frame
	Input.action_press("move_left")
	for i in 100: await physics_frame
	Input.action_release("move_left")
	check(absf(angle_difference(start,boat.rotation.y))>.1,"Helm turns ship")
	var wash = boat.wake
	check(wash.history.size()>5 and wash.multimesh.visible_instance_count>0,"Trailing foam and spray")
	var outside := true
	for i in wash.multimesh.visible_instance_count:
		var drop: Vector3 = wash.multimesh.get_instance_transform(i).origin
		if DisplayServer.get_name()=="headless": break # Dummy renderer returns identity transforms.
		for j in range(1,boat.form.sections.size()):
			var a: Dictionary = boat.form.sections[j-1]
			var b: Dictionary = boat.form.sections[j]
			if drop.z<a.z or drop.z>b.z:
				continue
			var u := inverse_lerp(a.z,b.z,drop.z)
			if absf(drop.x-lerpf(a.mid,b.mid,u))<lerpf(a.half,b.half,u)+.2:
				outside = false
			break
	if DisplayServer.get_name()!="headless": check(outside,"Spray outside hull")
	var old: Vector4 = wash.history[1]
	boat.freeze = true
	wash.advance(boat,yard.ocean._get_shader_material(),.1)
	var aged := old
	aged.z += .1
	check(wash.multimesh.visible_instance_count==0 and wash.history.has(aged),"Spray stops and foam ages in place")
	for i in 52:
		wash.advance(boat,yard.ocean._get_shader_material(),.1)
	check(wash.history.is_empty(),"Wash fades away")
	quit(0 if ok else 1)
