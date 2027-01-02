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

func mouse(at: Vector2,action := -1) -> void:
	var event: InputEventMouse
	if action<0:
		event = InputEventMouseMotion.new()
	else:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = action==1
		event = click
	event.position = at
	event.global_position = at
	root.push_input(event,true)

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
		ok = ok and bag.hovered==i and bag.items[i].get("description")=="LAMO! You are lost!"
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
	key(KEY_TAB)
	key(KEY_F2)
	ok = ok and not bag.visible and world.crew.panel.visible and not world.crew.me._input_enabled
	print("Inventory hover, drag, cancellation and menu checks passed ",ok)
	quit(0 if ok else 1)
