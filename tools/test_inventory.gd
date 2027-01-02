extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event,true)
	event.pressed = false
	root.push_input(event,true)

func mouse(at: Vector2,action := -1,button := MOUSE_BUTTON_LEFT,shift := false) -> void:
	var event: InputEventMouse
	if action<0:
		event = InputEventMouseMotion.new()
	else:
		var click := InputEventMouseButton.new()
		click.button_index = button
		click.shift_pressed = shift
		click.pressed = action==1
		event = click
	event.position = at
	event.global_position = at
	root.push_input(event,true)

func tap(at: Vector2,button := MOUSE_BUTTON_LEFT,shift := false) -> void:
	mouse(at,1,button,shift)
	mouse(at,0,button,shift)

func preview(filename: String) -> void:
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/"+filename+".png")
		await process_frame

func choose(bag,index: int,action: int) -> void:
	var point: Vector2 = bag.slot(index).get_center()
	mouse(point,1,MOUSE_BUTTON_RIGHT)
	mouse(point,0,MOUSE_BUTTON_RIGHT)
	var row: Vector2 = bag.menu_row(action).get_center()
	mouse(row,1)
	mouse(row,0)

func drag(bag,from: int,to: int) -> void:
	mouse(bag.slot(from).get_center(),1)
	mouse(bag.slot(to).get_center())
	mouse(bag.slot(to).get_center(),0)

func run() -> void:
	var world := preload("res://main.tscn").instantiate()
	root.add_child(world)
	var bag = world.crew.inventory
	for frame in 600:
		await physics_frame
		if world.spawned:
			break
	key(KEY_TAB)
	await process_frame
	var ok: bool = world.spawned and bag.visible and not world.crew.me._input_enabled
	for i in bag.items.size():
		var start: Vector2 = bag.slot(i).get_center()
		var target: int = (i+1)%bag.items.size()
		var end: Vector2 = bag.slot(target).get_center()
		mouse(start)
		ok = ok and bag.hovered==i and bag.items[i].get("description")=="LMAO! You are lost!"
		if i==0 and DisplayServer.get_name()!="headless":
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("res://.godot/inventory-preview.png")
		mouse(start,1)
		mouse(end)
		ok = ok and bag.dragging==i and bag.hovered==target
		mouse(end,0)
		ok = ok and bag.items[i].is_empty() and bag.items[target]==bag.BOTTLE
	mouse(bag.slot(0).get_center(),1)
	mouse(bag.origin()+Vector2(65,150),0)
	ok = ok and bag.items[0]==bag.BOTTLE and bag.dragging==-1
	mouse(bag.slot(0).get_center(),1)
	key(KEY_ESCAPE)
	mouse(Vector2(15,15),0)
	ok = ok and not bag.visible and bag.dragging==-1 and world.crew.me._input_enabled
	key(KEY_TAB)
	key(KEY_TAB)
	ok = ok and not bag.visible and bag.items[0]==bag.BOTTLE
	key(KEY_TAB)
	mouse(bag.origin()+Vector2(770,94),1)
	mouse(bag.origin()+Vector2(770,94),0)
	ok = ok and not bag.visible and world.crew.me._input_enabled
	mouse(Vector2.ZERO,1,MOUSE_BUTTON_WHEEL_UP)
	mouse(Vector2.ZERO,0,MOUSE_BUTTON_WHEEL_UP)
	ok = ok and bag.selected==bag.BAR-1
	key(KEY_TAB)
	choose(bag,0,1)
	ok = ok and bag.message=="LMAO! You are lost!"
	key(KEY_ESCAPE)
	choose(bag,0,3)
	ok = ok and bag.heading==bag.BOTTLE.name and not bag.message.is_empty()
	key(KEY_ESCAPE)
	choose(bag,0,0)
	ok = ok and bag.hotbar.back()==bag.BOTTLE and bag.items[0].is_empty()
	drag(bag,bag.TOTAL-1,7)
	drag(bag,7,bag.PACK)
	ok = ok and bag.hotbar[0]==bag.BOTTLE and bag.items[7].is_empty()
	print("Pack, hotbar and context actions ",ok)
	choose(bag,bag.PACK,2)
	key(KEY_TAB)
	for i in 35:
		await physics_frame
	ok = ok and bag.nearby.begins_with("drop:") and bag.hotbar[0].is_empty()
	if DisplayServer.get_name()!="headless":
		world.crew.me.camera_pivot.rotation.x = -.66
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/hotbar-preview.png")
		await process_frame
	key(KEY_E)
	var loot = world.crew.loot
	ok = ok and not bag.visible and bag.items[0]==bag.BOTTLE and loot.drops.is_empty()
	print("Drop and retrieve ",ok)
	for i in 2:
		await physics_frame
		key(KEY_E)
	# Collect actual geology blocks at their island positions, not test
	# meshes placed around the landing. Both the mesh and body must go.
	var pawn = world.crew.me
	var home: Vector3 = pawn.position
	var gathered := 0
	for id in loot.cells[Vector2i.ZERO]:
		if not loot.ground.has(id) or not id.contains(":stone:"):
			continue
		var stone = loot.ground[id]
		if stone.pos.y<.1:
			continue
		var surface = stone.model
		var collider = surface.get_node("RockCollision")
		pawn.teleport_to(stone.pos+Vector3.UP*.52)
		loot.refresh_nearby()
		key(KEY_E)
		await physics_frame
		ok = ok and not is_instance_valid(surface) and not is_instance_valid(collider)
		gathered+=1
		if gathered==2:
			break
	pawn.teleport_to(home)
	print("Generated rock collection ",gathered," ",ok)
	ok = ok and loot.collected.size()==4 and bag.notices.size()==4
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/gains.png")
		await process_frame
	key(KEY_TAB)
	drag(bag,0,12)
	mouse(bag.sort_box().get_center(),1)
	mouse(bag.sort_box().get_center(),0)
	ok = ok and bag.items[0]==bag.BOTTLE and bag.items[1].get("name")=="Rock" and bag.items[2].get("name")=="Stick"
	ok = ok and bag.items[1].get("count")==2 and bag.items[2].get("count")==2
	print("Gather, stack and sort ",ok)
	var sample: Array = [bag.STICK,bag.ROCK,bag.STICK,bag.BOTTLE,{"name":"Food","use":"eat"}]
	while sample.size()<bag.PACK:
		sample.append({})
	sample.append(bag.ROCK)
	loot.organize(sample)
	ok = ok and sample[0]==bag.BOTTLE and sample[1].name=="Food" and sample[2]==bag.ROCK
	ok = ok and sample[3].get("count")==2 and sample[bag.PACK]==bag.ROCK
	ok = ok and not loot.store_item([bag.BOTTLE],bag.ROCK)
	mouse(bag.slot(0).get_center())
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/sort.png")
		await process_frame
	mouse(bag.slot(1).get_center(),1)
	mouse(Vector2(10,10),0)
	ok = ok and bag.items[1].is_empty() and loot.drops.size()==1
	if not loot.drops.is_empty():
		var dropped = loot.ground[loot.drops.keys()[0]]
		ok = ok and dropped.item.name=="Rock" and dropped.model.get_child(0).mesh is SphereMesh
	key(KEY_TAB)
	for frame in 30:
		await physics_frame
	key(KEY_E)
	ok = ok and bag.items[1].get("count")==2 and bag.notices[0].text=="+2 Rock"
	print("Drag out and retrieve stack ",ok)
	key(KEY_TAB)
	tap(bag.slot(0).get_center())
	ok = ok and bag.dragging==0
	tap(bag.slot(6).get_center())
	ok = ok and bag.items[0].is_empty() and bag.items[6]==bag.BOTTLE
	var rock: Vector2 = bag.slot(1).get_center()
	var bar: Vector2 = bag.slot(bag.PACK).get_center()
	bag.items[1] = loot.counted(bag.ROCK,7)
	tap(rock,MOUSE_BUTTON_RIGHT,true)
	ok = ok and bag.held==3 and bag.slot_item(1).count==4
	tap(bar,MOUSE_BUTTON_RIGHT)
	tap(bar,MOUSE_BUTTON_RIGHT)
	ok = ok and bag.held==1 and bag.hotbar[0].count==2
	tap(bar)
	ok = ok and bag.items[1].count==4 and bag.hotbar[0].count==3
	tap(rock)
	tap(bag.slot(2).get_center(),MOUSE_BUTTON_RIGHT)
	ok = ok and bag.held==4 and bag.items[2].name=="Stick"
	tap(rock,MOUSE_BUTTON_RIGHT)
	ok = ok and bag.held==3 and bag.slot_item(1).get("count")==1
	tap(rock)
	print("Click to carry, split and distribute ",ok)
	tap(bag.ribbon(bag.BUILD).get_center())
	ok = ok and bag.page==bag.BUILD and bag.materials()=={"Rock":7,"Stick":2}
	await preview("materials")
	key(KEY_TAB)
	key(KEY_TAB)
	ok = ok and bag.visible and bag.page==bag.BUILD
	key(KEY_TAB)
	key(KEY_M)
	ok = ok and bag.visible and bag.page==bag.MAP
	key(KEY_M)
	key(KEY_TAB)
	ok = ok and bag.visible and bag.page==bag.BUILD
	tap(bag.ribbon(bag.MAP).get_center())
	var chart = bag.chart
	var mark: Vector2 = chart.bounds(bag.origin()).get_center()+Vector2(83,71)
	tap(mark,MOUSE_BUTTON_RIGHT)
	ok = ok and chart.menu_open and not chart.waypoint.is_finite()
	tap(chart.menu_row(0).get_center())
	ok = ok and chart.waypoint.is_finite() and not chart.tiles.is_empty()
	for i in chart.ICONS.size():
		var spot: Vector2 = mark+Vector2(61*i-220,-134+i%2*55)
		tap(spot,MOUSE_BUTTON_RIGHT)
		tap(chart.menu_row(1).get_center())
		tap(chart.icon_box(i).get_center())
	ok = ok and chart.markers.size()==chart.ICONS.size()
	await preview("chart")
	var other: Vector2 = mark+Vector2(113,45)
	tap(other,MOUSE_BUTTON_RIGHT)
	tap(chart.menu_row(0).get_center())
	var rect: Rect2 = chart.bounds(bag.origin())
	ok = ok and chart.screen(chart.waypoint,rect).distance_to(other)<1.
	chart.pan = Vector2(-250,0)
	var edge: Vector2 = chart.arrow_position(rect,chart.screen(chart.waypoint,rect))
	ok = ok and is_equal_approx(edge.x,rect.end.x-17.)
	await preview("waypoint-edge")
	chart.pan = Vector2.ZERO
	tap(mark+Vector2(-220,-134),MOUSE_BUTTON_RIGHT)
	tap(chart.menu_row(1).get_center())
	ok = ok and chart.markers.size()==chart.ICONS.size()-1
	tap(mark,MOUSE_BUTTON_RIGHT)
	await preview("chart-menu")
	key(KEY_ESCAPE)
	key(KEY_TAB)
	key(KEY_TAB)
	ok = ok and bag.visible and bag.page==bag.MAP
	tap(other,MOUSE_BUTTON_RIGHT)
	tap(chart.menu_row(0).get_center())
	ok = ok and not chart.waypoint.is_finite()
	var zoom_before: int = chart.level
	var hotbar_before: int = bag.selected
	tap(mark,MOUSE_BUTTON_WHEEL_UP)
	ok = ok and chart.level==zoom_before+1 and bag.selected==hotbar_before
	mouse(mark,1)
	var pan := InputEventMouseMotion.new()
	pan.position = mark+Vector2(40,0)
	pan.relative = Vector2(40,0)
	root.push_input(pan,true)
	mouse(pan.position,0)
	ok = ok and chart.pan.x<0 and not chart.panning
	var before: int = chart.visited.size()
	var old_pos: Vector3 = world.crew.me.position
	world.crew.me.position+=Vector3(120,0,0)
	chart.explore(world)
	world.crew.me.position = old_pos
	chart.explore(world)
	ok = ok and chart.visited.size()>before
	tap(bag.ribbon(bag.PACK_TAB).get_center())
	ok = ok and bag.page==bag.PACK_TAB
	chart.reset()
	ok = ok and chart.tiles.is_empty() and chart.visited.is_empty() and not chart.waypoint.is_finite()
	print("Materials, remembered page, waypoint and exploration ",ok)
	for tab in 3:
		for i in 5:
			mouse(bag.ribbon(tab).get_center())
			await process_frame
		print("Tab ",tab," extension ",bag.extension[tab])
		ok = ok and bag.extension[tab]>0
	key(KEY_TAB)
	key(KEY_TAB)
	key(KEY_F2)
	ok = ok and not bag.visible and world.crew.panel.visible and not world.crew.me._input_enabled
	print("Inventory hover, drag, cancellation and menu checks passed ",ok)
	quit(0 if ok else 1)
