extends SceneTree

const Ship = preload("res://ship.gd")
var ok := true

func _initialize():
	run.call_deferred()

func check(value: bool,label: String):
	print("PASS " if value else "FAIL ",label)
	ok = ok and value

func tap(point: Vector2):
	for pressed in [true,false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = point
		click.pressed = pressed
		root.push_input(click,true)

func run():
	var world = preload("res://main.tscn").instantiate()
	root.add_child(world)
	for frame in 900:
		await physics_frame
		if world.spawned:
			break
	var crew = world.crew
	var loot = crew.loot
	var bag = crew.inventory
	crew.open_inventory()
	await process_frame
	tap(bag.ribbon(bag.CRAFT).get_center())
	check(bag.page==bag.CRAFT,"Craft ribbon")
	loot.command(bag.MAKE,0,"")
	check(bag.available_count("Pickaxe")==0,"No free tools")
	bag.items[1] = loot.counted(bag.ROCK,13)
	bag.hotbar[5] = loot.counted(bag.ROCK,2)
	bag.items[2] = loot.counted(bag.STICK,17)
	var saved: Array = bag.items.duplicate()
	for i in bag.PACK:
		if bag.items[i].is_empty():
			bag.items[i] = bag.BOTTLE
	bag.hotbar.fill(bag.BOTTLE)
	loot.command(bag.MAKE,0,"")
	check(bag.available_count("Rock")==13 and bag.available_count("Stick")==17,"Full inventory preserves materials")
	bag.items.assign(saved)
	bag.hotbar.fill({})
	bag.hotbar[5] = loot.counted(bag.ROCK,2)
	bag.notices.clear()
	bag.queue_redraw()
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/recipes.png")
	for i in 4:
		tap(bag.recipe_box(i).get_center())
		check(bag.available_count(bag.TOOLS[i].name)==1,bag.TOOLS[i].name)
		loot.request(bag.items.find(bag.TOOLS[i]),bag.PACK+i)
	check(bag.available_count("Rock")+bag.available_count("Stick")+bag.available_count(bag.BOTTLE.name)==0,"Exact recipe costs across pack and bar")
	crew.close_inventory()
	crew.me.set_flying(true)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	var island = loot.islands[Vector2i.ZERO]
	var tree = island.trees[0]
	crew.me.position = tree.pos+Vector3.BACK*2
	cam.position = crew.me.position+Vector3.UP*2
	bag.select_slot(2)
	bag.items.fill(bag.BOTTLE)
	bag.hotbar[4] = bag.BOTTLE
	loot.strike(cam,"Axe")
	check(island.keys.has(tree.key) and bag.available_count("Wood")==0,"No partial reward when only one slot is free")
	bag.items.fill({})
	bag.hotbar[4] = {}
	loot.strike(cam,"Axe")
	check(not island.keys.has(tree.key) and bag.available_count("Wood")==3 and bag.available_count("Stick")==3,"Fell a generated tree")
	bag.select_slot(0)
	var old = island.surface.mesh
	for rock in island.rocks.duplicate():
		if rock.ore and rock.radius<3.:
			crew.me.position = rock.pos+Vector3.RIGHT*2
			cam.position = rock.pos+Vector3.UP*2.8
			cam.look_at(rock.pos,Vector3.FORWARD)
			loot.strike(cam,"Pickaxe")
			if bag.available_count("Ore")>0:
				break
	check(island.surface.mesh!=old and bag.available_count("Ore")>0 and bag.available_count("Rock")>=3,"Mine ore from generated shell and update terrain collision")
	var boat := Ship.new()
	world.yard.add_child(boat)
	world.yard.boat = boat
	boat.ocean = world.get_node("Ocean")
	boat.position = Vector3(350,8,320)
	boat.install(Vector3i.ZERO,Ship.FLOOR,0)
	boat.install(Vector3i.ZERO,Ship.MAST,0)
	bag.select_slot(3)
	crew.me.position = boat.position+Vector3.BACK
	cam.position = boat.position+Vector3(0,1.5,2)
	cam.look_at(boat.position+Vector3.UP*1.5)
	await physics_frame
	await physics_frame
	check(loot.equipped=="Flag" and loot.held_model!=null,"Hotbar selection equips flag")
	if Input.mouse_mode==Input.MOUSE_MODE_CAPTURED:
		tap(root.size*.5)
		await physics_frame
		await physics_frame
	else:
		loot.strike(cam,"Flag")
	check(boat.pieces.back().nodes[0].has_node("Ensign") and bag.hotbar[3].is_empty(),"Flag attaches to targeted mast")
	if DisplayServer.get_name()!="headless":
		cam.position = boat.position+Vector3(7,10,3)
		cam.look_at(boat.position+Vector3(0,9.6,1.3))
		for i in 5:
			await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/ensign.png")
	quit(0 if ok else 1)
