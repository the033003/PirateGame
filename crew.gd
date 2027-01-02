extends Node
# One authority per session. The world owns generation, this node owns the
# player roster and simulation. Only this fixed node path carries player RPCs.
const Player := preload("res://scenes/player/player.gd")
const PLAYER_SCENE := preload("res://scenes/player/player.tscn")
const PORT := 28741
const VERSION := 6
const MAX_CREW := 4
enum { SOLO, HOST, CONNECTING, CLIENT }

var role := SOLO
var world: Node3D
var me: Player
var ocean: Node3D
var remotes := {}
var queues := {}
var acknowledged := {}
var targets := {}
var pending: Array = []
var correction: Array = []
var sequence := 0
var round_id := 0
var tick := 0
var admitted := false
var clock_error := 0.
var slots := {}
var waiting := {}
var panel: PanelContainer
var inventory := preload("res://inventory.gd").new()
var loot := preload("res://loot.gd").new()
var resume_input := false
var address := LineEdit.new()
var status := Label.new()
var info := Label.new()
var buttons := {}
var connection_age := 0.

func _ready() -> void:
	world = get_parent()
	me = world.get_node("Player")
	ocean = world.get_node("Ocean")
	multiplayer.peer_connected.connect(_connected)
	multiplayer.peer_disconnected.connect(_departed)
	multiplayer.connection_failed.connect(_offline.bind("Connection failed"))
	multiplayer.server_disconnected.connect(_offline.bind("Host left"))
	make_menu()
	loot.name = "Loot"
	add_child(loot)

func host(port := PORT) -> Error:
	if role!=SOLO or not world.spawned:
		return ERR_BUSY
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port,MAX_CREW-1)
	if err!=OK:
		status.text = "Could not host on UDP %d" % port
		return err
	for ip in IP.get_local_addresses():
		if ip.contains(".") and not ip.contains(":") and not ip.begins_with("127.") and not ip.begins_with("169.254."):
			host_address=ip
			break
	round_id+=1
	role=HOST
	multiplayer.multiplayer_peer=peer
	me.flight_allowed=false
	if me.is_flying():
		me.reset_to_spawn()
		me.set_flying(false)
	world.refresh(world.focus)
	show_menu(false)
	return OK

func join(ip: String, port := PORT) -> Error:
	if role!=SOLO or not ip.is_valid_ip_address():
		status.text="Enter the host's LAN IP address"
		return ERR_INVALID_PARAMETER
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip,port)
	if err!=OK:
		status.text="Could not connect"
		return err
	connection_age=0.
	role=CONNECTING
	me.flight_allowed=false
	me.set_input_enabled(false)
	multiplayer.multiplayer_peer=peer
	status.text="Connecting..."
	return OK

func _offline(reason := "Solo") -> void:
	if role==SOLO:
		return
	# Keep the current world's local pickups and inventory when returning to solo.
	loot.packs.clear()
	role=SOLO
	multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer=OfflineMultiplayerPeer.new()
	slots.clear()
	reset_round()
	me.flight_allowed=true
	world.refresh(world.focus)
	status.text=reason
	show_menu(true)

func reset_round() -> void:
	for id in remotes.keys():
		remove_actor(id)
	waiting.clear()
	targets.clear()
	pending.clear()
	correction.clear()
	sequence=0
	clock_error=0.
	admitted=false
	ocean.clear_interaction_sources()

func change_seed(number: int) -> void:
	if role in [CLIENT,CONNECTING]:
		return
	if role==HOST:
		round_id+=1
		reset_round()
		begin_world.rpc(VERSION,round_id,number,ocean.wave_clock)
	world.start_seed(number)

func _connected(id: int) -> void:
	if role!=HOST:
		return
	for slot in range(1,MAX_CREW):
		if not slots.values().has(slot):
			slots[id]=slot
			begin_world.rpc_id(id,VERSION,round_id,world.world_seed,ocean.wave_clock)
			return

func _departed(id: int) -> void:
	loot.packs.erase(id)
	slots.erase(id)
	waiting.erase(id)
	remove_actor(id)

func remove_actor(id: int) -> void:
	if remotes.has(id):
		remotes[id].queue_free()
		remotes.erase(id)
	queues.erase(id)
	acknowledged.erase(id)
	targets.erase(id)

@rpc("authority","call_remote","reliable")
func begin_world(version: int, generation: int, seed_value: int, clock: float) -> void:
	if role not in [CONNECTING,CLIENT]:
		return
	if version!=VERSION:
		_offline("Different game build")
		return
	role=CLIENT
	reset_round()
	round_id=generation
	ocean.wave_clock=clock
	world.start_seed(seed_value)
	show_menu(false)

func landed() -> void:
	if role==CLIENT:
		ready_for_spawn.rpc_id(1,round_id)
	if role==HOST:
		for id in waiting.keys():
			spawn_guest(id)
	me.set_input_enabled(not panel.visible and role not in [CLIENT,CONNECTING])

@rpc("any_peer","call_remote","reliable")
func ready_for_spawn(generation: int) -> void:
	var id := multiplayer.get_remote_sender_id()
	if role!=HOST or generation!=round_id or not slots.has(id) or remotes.has(id):
		return
	if world.spawned:
		spawn_guest(id)
	else:
		waiting[id]=true

func actor(id: int) -> Player:
	if remotes.has(id):
		return remotes[id]
	var pawn: Player = PLAYER_SCENE.instantiate()
	pawn.name="Sailor%d"%id
	pawn.local=false
	pawn.flight_allowed=false
	pawn.ocean=ocean
	pawn.get_node("CameraPivot/Camera3D").current=false
	world.add_child(pawn)
	pawn.add_child(preload("res://sailor.gd").new())
	if role==CLIENT:
		pawn.get_node("CollisionShape3D").disabled=true
	remotes[id]=pawn
	return pawn

func spawn_guest(id: int) -> void:
	waiting.erase(id)
	var pawn := actor(id)
	var offset := Vector3.RIGHT.rotated(Vector3.UP,TAU*slots[id]/3.)*1.15
	pawn.teleport_to(world.landing+offset)
	pawn.face_heading(world.landing_yaw)
	pawn.set_spawn_here()
	queues[id]=[]
	acknowledged[id]=0
	welcome.rpc_id(id,round_id,pawn.motor_state(),ocean.wave_clock)
	loot.welcome(id)

@rpc("authority","call_remote","reliable")
func welcome(generation: int, state: Array, clock: float) -> void:
	if role!=CLIENT or generation!=round_id:
		return
	me.restore_motor(state)
	me.set_spawn_here()
	ocean.wave_clock=clock
	admitted=true
	me.set_input_enabled(not panel.visible)

# Include recent inputs to recover short losses without stalling on a reliable channel.
@rpc("any_peer","call_remote","unreliable_ordered",1)
func inputs(generation: int, last: int, commands: PackedVector4Array) -> void:
	var id := multiplayer.get_remote_sender_id()
	if role!=HOST or generation!=round_id or not queues.has(id) or commands.size()>4:
		return
	var queue: Array=queues[id]
	var latest: int=acknowledged[id] if queue.is_empty() else queue.back()[0]
	if last<=latest or last>latest+600:
		return
	for i in commands.size():
		var number := last-commands.size()+1+i
		var cmd := commands[i]
		if number<=latest or not cmd.is_finite():
			continue
		cmd.z=wrapf(cmd.z,-PI,PI)
		cmd.w=clampf(cmd.w,0.,15.)
		queue.append([number,cmd])
	while queue.size()>8:
		queue.pop_front()

func server_step(dt: float) -> void:
	for id in remotes:
		var pawn: Player=remotes[id]
		var queue: Array=queues[id]
		var cmd := Vector4(0,0,pawn.rotation.y,0)
		if not queue.is_empty():
			var item: Array=queue.pop_front()
			acknowledged[id]=item[0]
			cmd=item[1]
		pawn.simulate(cmd,dt,ocean.wave_clock)
	if tick%3==0 and not remotes.is_empty():
		var states := {1:me.motor_state()}
		for id in remotes:
			states[id]=remotes[id].motor_state()
		var water: PackedVector4Array=ocean.interaction_frame()
		for id in remotes:
			snapshot.rpc_id(id,round_id,acknowledged[id],ocean.wave_clock,states,water)

@rpc("authority","call_remote","unreliable_ordered",2)
func snapshot(generation: int, ack: int, clock: float, states: Dictionary, water: PackedVector4Array) -> void:
	if role!=CLIENT or generation!=round_id or not admitted:
		return
	var self_id := multiplayer.get_unique_id()
	ocean.apply_interaction_frame(water)
	clock_error=clock-ocean.wave_clock
	correction=[ack,states[self_id]]
	states.erase(self_id)
	for id in remotes.keys():
		if not states.has(id):
			remove_actor(id)
	for id in states:
		if not remotes.has(id):
			actor(id).restore_motor(states[id])
	targets=states

func client_step(dt: float, cmd: Vector4) -> void:
	var adjust := clampf(clock_error,-dt*.1,dt*.1)
	ocean.wave_clock+=adjust
	clock_error-=adjust
	if not correction.is_empty():
		var ack: int=correction[0]
		while not pending.is_empty() and pending.front()[0]<=ack:
			pending.pop_front()
		var prior := me.position
		var visual := me.eye_offset
		me.restore_motor(correction[1])
		for frame in pending:
			me.simulate(frame[1],dt,frame[2])
		# Replay must not apply camera step smoothing a second time.
		me.eye_offset=visual+prior-me.position if prior.distance_to(me.position)<.65 else Vector3.ZERO
		correction.clear()
	sequence+=1
	pending.append([sequence,cmd,ocean.wave_clock])
	if pending.size()>60:
		pending.pop_front()
	var batch := PackedVector4Array()
	for i in range(maxi(0,pending.size()-4),pending.size()):
		batch.append(pending[i][1])
	inputs.rpc_id(1,round_id,sequence,batch)
	me.simulate(cmd,dt,ocean.wave_clock)

func _physics_process(dt: float) -> void:
	tick+=1
	if not world.spawned or role==CONNECTING:
		return
	if role==SOLO and (world.yard.steering or world.yard.climbing):
		return
	var cmd := me.read_command()
	if role==CLIENT:
		if admitted:
			client_step(dt,cmd)
	else:
		me.simulate(cmd,dt,ocean.wave_clock)
		if role==HOST:
			server_step(dt)

func _exit_tree() -> void:
	if role!=SOLO:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer=OfflineMultiplayerPeer.new()

func _process(dt: float) -> void:
	if role==CONNECTING:
		connection_age+=dt
		if connection_age>12.:
			_offline("No reply from the host")
	for id in targets:
		var pawn: Player=remotes[id]
		var state: Array=targets[id]
		var weight := 1.-exp(-dt*20.)
		pawn.position=pawn.position.lerp(state[0],weight) if pawn.position.distance_to(state[0])<6. else state[0]
		pawn.rotation.y=lerp_angle(pawn.rotation.y,state[2],weight)
		pawn.velocity=state[1]
		pawn.swimming=state[4]
	info.text="" if role==SOLO else "%s   %d / %d   F2" % [["Solo","Hosting","Joining","Crew"][role],remotes.size()+1,MAX_CREW]
	if panel.visible:
		address.visible=role==SOLO
		buttons["Host a crew"].visible=role==SOLO
		buttons["Host a crew"].disabled=not world.spawned
		buttons["Join by IP"].visible=role==SOLO
		buttons["Leave session"].visible=role!=SOLO
		buttons["Leave session"].text="Cancel connection" if role==CONNECTING else "Leave session"
		if role in [CLIENT,HOST]:
			status.text="Seed %d    /    %d of %d aboard" % [world.world_seed,remotes.size()+1,MAX_CREW]
			if role==HOST:
				status.text+="\nHost address   "+host_address

var host_address := "127.0.0.1"

func make_menu() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	inventory.world = world
	layer.add_child(inventory.hud)
	layer.add_child(inventory)
	inventory.close_requested.connect(close_inventory)
	inventory.build_requested.connect(world.yard.menu_select)
	layer.add_child(info)
	info.position=Vector2(24,62)
	info.add_theme_constant_override("outline_size",5)
	panel=PanelContainer.new()
	layer.add_child(panel)
	panel.position=Vector2(24,98)
	var card := StyleBoxFlat.new()
	card.bg_color=Color("102734f5")
	card.set_corner_radius_all(10)
	card.set_content_margin_all(22)
	card.border_width_top=3
	card.border_color=Color("d9b670")
	panel.add_theme_stylebox_override("panel",card)
	var column := VBoxContainer.new()
	panel.add_child(column)
	column.custom_minimum_size.x=330
	column.add_theme_constant_override("separation",12)
	var title_label := Label.new()
	title_label.text="Crew quarters"
	title_label.add_theme_font_size_override("font_size",26)
	title_label.add_theme_color_override("font_color",Color("f7dda3"))
	column.add_child(title_label)
	status.add_theme_color_override("font_color",Color("b6d8df"))
	column.add_child(status)
	status.text="LAN crew   |   UDP %d" % PORT
	address.placeholder_text="Host IP address"
	address.text="127.0.0.1"
	column.add_child(address)
	for title in ["Host a crew","Join by IP","Leave session","Resume"]:
		var button := Button.new()
		buttons[title]=button
		button.custom_minimum_size.y=40
		button.text=title
		column.add_child(button)
		button.pressed.connect(menu_action.bind(title))
	var hint := Label.new()
	hint.text="F2  /  Esc    Close menu"
	hint.add_theme_color_override("font_color",Color("91b4bc"))
	column.add_child(hint)
	panel.hide()

func menu_action(title: String) -> void:
	match title:
		"Host a crew": host()
		"Join by IP": join(address.text.strip_edges())
		"Leave session": _offline()
		"Resume": show_menu(false)

func show_menu(open: bool) -> void:
	inventory.dismiss()
	panel.visible=open
	me.set_input_enabled(not open and world.spawned and role!=CONNECTING and (role!=CLIENT or admitted))

func close_inventory() -> void:
	inventory.dismiss()
	me.set_input_enabled(resume_input)

func open_inventory() -> void:
	inventory.can_build = role==SOLO and not world.yard.steering
	resume_input = me._input_enabled
	me.set_input_enabled(false)
	inventory.show()
	inventory.queue_redraw()

func _input(event: InputEvent) -> void:
	var ready_for_items: bool = not panel.visible and world.spawned and role!=CONNECTING and (role!=CLIENT or admitted)
	if ready_for_items and (inventory.visible or not world.yard.building) and event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		var step := 1 if event.button_index==MOUSE_BUTTON_WHEEL_DOWN else -1
		if inventory.visible and inventory.page==inventory.MAP:
			inventory.chart.zoom(step)
		else:
			inventory.select_slot(inventory.selected+step)
		inventory.queue_redraw()
		get_viewport().set_input_as_handled()
	if event is InputEventKey and event.pressed and not event.echo:
		if ready_for_items and event.keycode==KEY_M:
			if inventory.visible and inventory.page==inventory.MAP:
				close_inventory()
			else:
				if not inventory.visible:
					open_inventory()
				inventory.quick_map()
			get_viewport().set_input_as_handled()
		elif inventory.visible and event.keycode==KEY_ESCAPE:
			inventory.back()
			get_viewport().set_input_as_handled()
		elif inventory.visible and event.keycode==KEY_TAB:
			close_inventory()
			get_viewport().set_input_as_handled()
		elif ready_for_items and event.keycode==KEY_TAB:
			open_inventory()
			get_viewport().set_input_as_handled()
		elif ready_for_items and not inventory.visible and event.keycode==KEY_E and world.yard.toggle_helm():
			get_viewport().set_input_as_handled()
		elif ready_for_items and not inventory.visible and event.keycode==KEY_E and inventory.nearby:
			loot.take(inventory.nearby)
			get_viewport().set_input_as_handled()
		elif event.keycode==KEY_F2 or (event.keycode==KEY_ESCAPE and panel.visible):
			show_menu(not panel.visible)
			get_viewport().set_input_as_handled()
