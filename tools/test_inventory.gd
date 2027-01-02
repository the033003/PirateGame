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

func mouse(at: Vector2,action := -1,button := MOUSE_BUTTON_LEFT) -> void:
	var event: InputEventMouse
	if action<0:
		event = InputEventMouseMotion.new()
	else:
		var click := InputEventMouseButton.new()
		click.button_index = button
		click.pressed = action==1
		event = click
	event.position = at
	event.global_position = at
	root.push_input(event,true)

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
	mouse(Vector2(15,15),0)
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
	drag(bag,bag.BUNDLE-1,7)
	drag(bag,7,bag.PACK)
	ok = ok and bag.hotbar[0]==bag.BOTTLE and bag.items[7].is_empty()
	print("Pack, hotbar and context actions ",ok)
	choose(bag,bag.PACK,2)
	key(KEY_TAB)
	for i in 35:
		await physics_frame
	ok = ok and bag.nearby!=0 and bag.hotbar[0].is_empty()
	if DisplayServer.get_name()!="headless":
		world.crew.me.camera_pivot.rotation.x = -.66
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/hotbar-preview.png")
		await process_frame
	key(KEY_E)
	ok = ok and bag.visible and bag.cargo==bag.BOTTLE
	mouse(bag.slot(bag.BUNDLE).get_center())
	if DisplayServer.get_name()!="headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("res://.godot/bundle-preview.png")
	drag(bag,bag.BUNDLE,10)
	ok = ok and bag.items[10]==bag.BOTTLE and world.crew.loot.bundles.is_empty()
	print("Drop and retrieve ",ok)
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
