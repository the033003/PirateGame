extends SceneTree
const PORT := 29471
var scene
var crew
var me
var stage := "loading"

func _initialize() -> void:
	run.call_deferred()

func wait_until(predicate: Callable, description: String) -> void:
	stage=description
	for i in 1500:
		if predicate.call():
			print("PASS ",stage)
			return
		await physics_frame
	printerr("Timeout: ",stage," role=",crew.role," roster=",crew.remotes.keys()," seed=",scene.world_seed)
	quit(1)
	await tree_changed

func run() -> void:
	scene=preload("res://main.tscn").instantiate()
	root.add_child(scene)
	crew=scene.crew
	me=crew.me
	var host := OS.get_cmdline_user_args().has("host")
	if host:
		scene.start_seed(1340)
	await wait_until(func():return scene.spawned and me.is_on_floor(),"solo landed")
	if host:
		if crew.host(PORT)!=OK:
			quit(1)
			return
		crew.ocean.register_interaction_source({"pos":Vector2(42,73),"kind":2})
		print("LISTENING")
		await wait_until(func():return crew.remotes.size()==1,"guest spawned")
		await wait_until(func():return not crew.loot.drops.is_empty(),"guest dropped a bottle")
		crew.loot.take(crew.loot.drops.keys()[0])
		await wait_until(func():return crew.inventory.items[1]==crew.inventory.BOTTLE,"host retrieved guest item")
		await wait_until(func():return crew.loot.collected.size()==2,"guest collected two shared resources")
		var pack = crew.loot.packs.values()[0]
		await wait_until(func():return not pack[crew.inventory.PACK].is_empty(),"host accepted split stack")
		var guest=crew.remotes.values()[0]
		var pos: Vector3=guest.position
		Input.action_press("move_right")
		for i in 24: await physics_frame
		Input.action_release("move_right")
		await wait_until(func():return guest.position.distance_to(pos)>1.2,"host received guest movement")
		print("Guest authoritative ",guest.position)
		for i in 75: await physics_frame
		crew.change_seed(1341)
		await wait_until(func():return scene.spawned and crew.remotes.size()==1,"guest rejoined changed world")
		await wait_until(func():return crew.remotes.is_empty() and crew.slots.is_empty(),"disconnect cleanup")
	else:
		if crew.join("127.0.0.1",PORT)!=OK:
			quit(1)
			return
		await wait_until(func():return crew.admitted and crew.remotes.has(1) and scene.world_seed==1340,"late join seed and host")
		if crew.ocean.interaction_frame().size()!=2 or crew.ocean.interaction_frame()[0].x!=42:
			printerr("Missing water interaction")
			quit(1)
			return
		print("PASS late join ocean interactions")
		crew.loot.request(0,crew.inventory.DROP)
		await wait_until(func():return crew.inventory.items[0].is_empty() and crew.loot.drops.is_empty(),"shared item transfer")
		await wait_until(func():return not crew.inventory.nearby.is_empty(),"nearby resource")
		crew.loot.take(crew.inventory.nearby)
		await wait_until(func():return crew.inventory.items[0].get("category")=="Crafting","guest received resource")
		for key in crew.loot.ground:
			var entry = crew.loot.ground[key]
			if entry.item.name==crew.inventory.items[0].name and entry.pos.distance_to(me.position)<crew.loot.REACH:
				crew.loot.take(key)
				break
		await wait_until(func():return crew.inventory.items[0].get("count")==2,"guest received stack")
		crew.loot.move_portion(0,crew.inventory.PACK,1)
		await wait_until(func():return crew.inventory.hotbar[0]==crew.inventory.items[0] and not crew.inventory.items[0].has("count"),"guest received split stack")
		crew.change_seed(91)
		if scene.world_seed!=1340 or me.flight_allowed or not me.camera.current:
			quit(1)
			return
		var pos: Vector3=me.position
		Input.action_press("move_left")
		for i in 24: await physics_frame
		Input.action_release("move_left")
		await wait_until(func():return me.position.distance_to(pos)>1.2 and crew.remotes[1].position.distance_to(scene.landing)>1.2,"client predicted and received host movement")
		for i in 15: await physics_frame
		print("Guest predicted ",me.position)
		await wait_until(func():return crew.admitted and scene.world_seed==1341 and me.is_on_floor() and crew.remotes.has(1),"new seed grounded and synchronized")
		for i in 15: await physics_frame
		crew._offline()
		for i in 4: await physics_frame
		if crew.role!=crew.SOLO or not crew.remotes.is_empty():
			quit(1)
			return
	print("PASS network session")
	quit()
