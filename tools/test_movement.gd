extends SceneTree
const Motor := preload("res://scenes/player/player.gd")
var pawn: Motor
var passed := true
var dt := 1./Engine.physics_ticks_per_second

func _initialize() -> void:
	run.call_deferred()

func verify(ok: bool, message: String) -> void:
	passed=passed and ok
	print("PASS " if ok else "FAIL ",message)

func step(x: float, z: float, buttons := 0) -> void:
	await physics_frame
	pawn.simulate(Vector4(x,z,0,buttons),dt,0.)

func run() -> void:
	var deck := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size=Vector3(80,1,80)
	col.shape=box
	deck.position.y=-.5
	deck.add_child(col)
	root.add_child(deck)
	pawn=preload("res://scenes/player/player.tscn").instantiate()
	root.add_child(pawn)
	pawn.teleport_to(Vector3.UP*.13)
	for i in 18: await step(0,0)
	verify(pawn.grounded,"ground contact")
	for i in 12: await step(1,-1)
	verify(absf(pawn.velocity.length()-pawn.walk_speed)<.01,"diagonal speed limited")
	var start := pawn.position
	for i in 6: await step(0,0)
	verify(pawn.velocity.is_zero_approx() and pawn.position.distance_to(start)<.16,"walk stop %.3f m"%pawn.position.distance_to(start))
	for i in 12: await step(0,-1,Motor.RUN)
	verify(absf(pawn.velocity.length()-pawn.sprint_speed)<.01,"sprint")
	start=pawn.position
	for i in 7: await step(0,0)
	verify(pawn.velocity.is_zero_approx() and pawn.position.distance_to(start)<.32,"sprint stop %.3f m"%pawn.position.distance_to(start))
	for i in 10: await step(0,-1)
	for i in 5: await step(0,1)
	verify(pawn.velocity.z>0.,"direction reversal")
	await step(0,0,Motor.JUMP)
	verify(pawn.velocity.y>6.,"jump")
	for i in 10: await step(0,0)
	var speed := pawn.velocity.y
	await step(0,0,Motor.JUMP)
	verify(pawn.velocity.y<speed,"no double jump")
	for i in 60: await step(0,0)
	verify(pawn.grounded,"landed")
	pawn.teleport_to(Vector3.UP*.085)
	for i in 12:
		await step(0,0,Motor.JUMP if i==0 else 0)
	verify(pawn.velocity.y>0.,"buffered jump on landing")
	pawn.teleport_to(Vector3(39.8,.1,0))
	for i in 16: await step(0,0)
	for i in 18:
		await step(1,0)
		if not pawn.grounded: break
	verify(not pawn.grounded,"left ledge")
	await step(1,0,Motor.JUMP)
	verify(pawn.velocity.y>6.,"coyote jump")
	var stair := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var riser := BoxShape3D.new()
	riser.size=Vector3(4,.24,4)
	shape.shape=riser
	stair.add_child(shape)
	stair.position=Vector3(3,.12,6)
	root.add_child(stair)
	pawn.teleport_to(Vector3(0,.1,6))
	for i in 12: await step(0,0)
	for i in 30: await step(1,0)
	verify(pawn.position.x>1.5 and pawn.position.y>.22,"stepped onto 24 cm ledge")
	stair.position=Vector3(3,.36,6)
	riser.size.y=.72
	pawn.teleport_to(Vector3(0,.1,6))
	for i in 12: await step(0,0)
	for i in 30: await step(1,0)
	verify(pawn.position.x<1. and pawn.position.y<.1,"tall wall blocks step")
	var platform := AnimatableBody3D.new()
	platform.position=Vector3(0,5,0)
	platform.add_child(col.duplicate())
	root.add_child(platform)
	pawn.teleport_to(Vector3(0,5.6,0))
	for i in 18: await step(0,0)
	for i in 60:
		platform.position.x+=.03
		await step(0,0)
	verify(pawn.grounded and absf(pawn.position.x-platform.position.x)<.14,"moving deck carries player")
	var wall := CollisionShape3D.new()
	wall.shape = BoxShape3D.new()
	wall.shape.size = Vector3(.3,4,6)
	wall.position = Vector3(.62,2.5,0)
	platform.add_child(wall)
	for i in 24:
		platform.position.x+=.15
		await step(1,0)
	var takeoff := platform.to_local(pawn.position)
	var touched := false
	var lag := 0.
	for i in 55:
		platform.position.x+=.15
		await step(1 if i<6 else 0,0,Motor.JUMP if i==0 else 0)
		if not pawn.grounded and pawn.is_on_wall():
			touched = true
		lag = maxf(lag,takeoff.x-platform.to_local(pawn.position).x)
	verify(touched and pawn.grounded and lag<.35,"jump against moving wall, max drift %.3f m"%lag)
	quit(0 if passed else 1)
