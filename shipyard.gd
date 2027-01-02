extends Node3D

const Ship = preload("res://ship.gd")
const REACH := 7.5
var boat: Ship
var building := false
var tool := 0
var side := 0
var ghost: MeshInstance3D
var hand := Node3D.new()
var hud := Label.new()
var cross := Label.new()
var cell := Vector3i.ZERO
var snap := 0
var permitted := false
var hint := ""
var near := false
var wheel := false
var steering := false
var wheel_cell := Vector3i.ZERO
var push_velocity := Vector3.ZERO
var helm_yaw := 0.
var removing := false
var marked := -1
var highlight := StandardMaterial3D.new()
var swing := 0.0
var fill := false
var run_cells := []
var previews := []
var batches := []
@onready var world = get_parent()
@onready var player = world.get_node("Player")
@onready var ocean = world.get_node("Ocean")

func _ready():
	var layer := CanvasLayer.new()
	add_child(layer)
	for label in [hud,cross]:
		layer.add_child(label)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size",20)
		label.add_theme_constant_override("outline_size",6)
		label.add_theme_color_override("font_outline_color",Color("102838"))
		label.grow_horizontal = Control.GROW_DIRECTION_BOTH
		label.grow_vertical = Control.GROW_DIRECTION_BOTH
		label.hide()
	cross.text = "+"
	cross.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	hud.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	hud.position.y -= 182
	highlight.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	highlight.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	highlight.albedo_color = Color(1,.13,.05,.64)
	player.camera.add_child(hand)
	hand.position = Vector3(.34,-.31,-.58)
	hand.hide()
	for part in [[Vector3(0,-.14,.14),Vector3(.11,.13,.36),Ship.BLUE],[Vector3(0,-.08,0),Vector3(.12,.13,.12),Color("c68a60")],[Vector3.ZERO,Vector3(.045,.38,.045),Ship.DARK],[Vector3(0,.18,0),Vector3(.12,.13,.25),Ship.LIGHT]]:
		var block := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = part[1]
		block.mesh = mesh
		block.position = part[0]
		var mat := StandardMaterial3D.new()
		mat.albedo_color = part[2]
		block.material_override = mat
		block.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		hand.add_child(block)
	select(0)

func select(index: int):
	mark(-1)
	removing = index==Ship.NAMES.size()
	for preview in previews:
		preview.queue_free()
	previews.clear()
	tool = wrapi(index,0,Ship.NAMES.size())
	if ghost:
		ghost.queue_free()
	ghost = Ship.model(tool,true)
	add_child(ghost)
	ghost.hide()
	permitted = false

func reset():
	steering = false
	wheel = false
	push_velocity = Vector3.ZERO
	mark(-1)
	player.on_ship_deck = false
	player.deck_in_reach = false
	batches.clear()
	for preview in previews:
		preview.hide()
	if boat:
		boat.queue_free()
	boat = null
	building = false
	ghost.hide()
	hand.hide()
	hud.hide()
	cross.hide()

func active() -> bool:
	return world.spawned and world.crew.role==0 and not world.crew.panel.visible and player._input_enabled and not world.crew.inventory.visible

func menu_select(index: int):
	if steering or world.crew.role!=0:
		return
	building = true
	world.banner.hide()
	player.set_input_enabled(true)
	select(index)

func toggle_helm() -> bool:
	if steering:
		steering = false
		boat.rudder = 0.
		player.velocity = boat.linear_velocity
		return true
	if not active() or not wheel or not boat or boat.fittings.get(wheel_cell)!=Ship.WHEEL:
		return false
	building = false
	mark(-1)
	player.set_flying(false)
	steering = true
	helm_yaw = boat.rotation.y
	player.face_heading(helm_yaw)
	player.pitch = -.18
	player.camera_pivot.rotation.x = player.pitch
	anchor_helm()
	return true

func anchor_helm():
	player.rotation.y += angle_difference(helm_yaw,boat.rotation.y)
	helm_yaw = boat.rotation.y
	player.position = boat.to_global(Ship.point(wheel_cell)+Vector3(0,.015,.86))
	player.velocity = Vector3.ZERO

func _unhandled_input(event):
	if not active() or steering:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k = event.keycode
		if k==KEY_B or (building and k==KEY_ESCAPE):
			building = not building
			world.banner.hide()
			permitted = false
		elif building and k>=KEY_1 and k<=KEY_8:
			select(k-KEY_1)
		elif building and k==KEY_R:
			side = (side+1)%4
			permitted = false
		elif building and k==KEY_F:
			fill = not fill
			permitted = false
		elif building and k==KEY_Z:
			undo()
		elif building and k==KEY_X:
			select(tool if removing else Ship.NAMES.size())
		else:
			return
	elif event is InputEventMouseButton and event.pressed and building:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if removing: delete_target()
				else: place()
			MOUSE_BUTTON_RIGHT: undo()
			MOUSE_BUTTON_WHEEL_UP: select(tool-1)
			MOUSE_BUTTON_WHEEL_DOWN: select((tool+1)%Ship.NAMES.size())
	else:
		return
	get_viewport().set_input_as_handled()

func undo():
	if not boat or not near or removing:
		return
	if boat.pieces.size()>1:
		if batches.is_empty():
			return
		var count: int = batches.pop_back()
		for i in count:
			boat.undo()
	elif boat.freeze:
		boat.queue_free()
		boat = null
		batches.clear()
	permitted = false

func place():
	if not permitted or not ghost.visible:
		return
	if not boat:
		boat = Ship.new()
		boat.ocean = ocean
		add_child(boat)
		boat.global_transform = ghost.global_transform
		snap = 0
	if tool==Ship.WHEEL:
		snap = 0
	boat.install(cell,tool,snap)
	for c in run_cells:
		boat.install(c,tool,snap)
	batches.append(1+run_cells.size())
	permitted = false
	swing = 1

func mark(index: int):
	if marked==index:
		return
	if marked>=0 and boat:
		boat.pieces[marked].nodes[0].material_overlay = null
	marked = index
	if marked>=0:
		boat.pieces[marked].nodes[0].material_overlay = highlight

func aim_remove():
	hint = "Aim at a ship piece"
	var eye: Vector3 = player.camera.global_position
	var ray: Vector3 = -player.camera.global_basis.z
	var query := PhysicsRayQueryParameters3D.create(eye,eye+ray*REACH,1,[player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if boat and hit.get("collider")==boat:
		var shape := boat.shape_owner_get_owner(boat.shape_find_owner(hit.shape))
		for i in boat.pieces.size():
			if shape in boat.pieces[i].nodes:
				mark(i)
				hint = boat.removal_block(i)
				if hint.is_empty():
					hint = "Click to remove "+Ship.NAMES[boat.pieces[i].kind]
				return
	mark(-1)

func delete_target():
	if marked<0 or not boat.removal_block(marked).is_empty():
		return
	var index := marked
	mark(-1)
	batches.clear()
	if boat.pieces.size()==1:
		boat.queue_free()
		boat = null
		push_velocity = Vector3.ZERO
	else:
		boat.remove_piece(index)
	swing = 1.

func ground(p: Vector3) -> float:
	return ocean.bed_height(Vector2(p.x,p.z))

func aim():
	run_cells.clear()
	var eye: Vector3 = player.camera.global_position
	var ray: Vector3 = -player.camera.global_basis.z
	var query := PhysicsRayQueryParameters3D.create(eye,eye+ray*REACH,1,[player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	permitted = false
	ghost.hide()
	hint = "Aim at dry ground" if not boat else "Aim at a deck edge or support"
	snap = side
	if not boat:
		if tool!=Ship.FLOOR:
			hint = "Start with a deck tile   [1]"
			return
		if hit.is_empty():
			return
		cell = Vector3i.ZERO
		ghost.global_transform = Transform3D(Basis(Vector3.UP,player.rotation.y+side*PI/2),hit.position+Vector3.UP*.42)
		permitted = hit.normal.y>.8 and ground(hit.position)>.05
	else:
		var origin := boat.to_local(eye)
		var dir := boat.global_basis.inverse()*ray
		var limit: float = REACH if hit.is_empty() else eye.distance_to(hit.position)+.15
		var best := INF
		var found := false
		# Cast against local deck planes too, so the ghost can extend out
		# over open air where there is no collider under the reticle.
		for c in boat.decks:
			var p := Ship.point(c)
			if origin.distance_squared_to(p)>110:
				continue
			var t := (p.y-origin.y)/dir.y if absf(dir.y)>.001 else INF
			if t<0 or t>limit:
				continue
			var delta := origin+dir*t-p
			var extent := maxf(absf(delta.x),absf(delta.z))
			if extent>1.4 and tool!=Ship.FLOOR:
				continue
			var edge := nearest_edge(delta)
			var target: Vector3i = c
			if tool==Ship.FLOOR:
				target += Ship.DIR[edge]
				if extent<.5 or boat.decks.has(target):
					continue
			var error := (origin+dir*t).distance_to(Ship.point(target))
			if error>2.05 or error+t*.04>=best:
				continue
			best = error+t*.04
			cell = target
			snap = edge if tool in [Ship.HULL,Ship.RAIL] else side
			found = true
		if tool==Ship.FLOOR:
			for part in boat.pieces:
				if part.kind not in [Ship.POST,Ship.STAIRS]:
					continue
				var top: Vector3i = part.cell+Vector3i.UP
				if part.kind==Ship.STAIRS:
					top += Ship.DIR[part.side]
				if boat.decks.has(top):
					continue
				var anchor := Ship.point(part.cell)+Vector3.UP*1.9
				if part.kind==Ship.STAIRS:
					anchor += Vector3(Ship.DIR[part.side])*1.1
				var t := (anchor-origin).dot(dir)
				if t>0 and t<limit+.5 and (origin+dir*t).distance_to(anchor)<.83:
					cell = top
					found = true
					break
		if not found:
			return
		if tool in [Ship.FLOOR,Ship.MAST,Ship.WHEEL]:
			snap = 0
		ghost.global_transform = boat.global_transform*Transform3D(Basis(Vector3.UP,snap*PI/2),Ship.point(cell))
		permitted = boat.allows(cell,tool,snap)
		if cell.y==0 and tool==Ship.FLOOR and ground(ghost.position)>ghost.position.y-.12:
			permitted = false
	if overlaps_player():
		permitted = false
	ghost.show()
	ghost.material_override.albedo_color = Color(.17,1,.74,.54) if permitted else Color(1,.23,.15,.48)
	hint = "Click to fit" if permitted else "Blocked • move clear or choose another socket"
	if tool in [Ship.HULL,Ship.RAIL]:
		if permitted and fill:
			for signum in [-1,1]:
				var step: Vector3i = Ship.DIR[(snap+1)%4]*signum
				var c := cell+step
				while boat.allows(c,tool,snap):
					var pose := Transform3D(ghost.global_basis,boat.to_global(Ship.point(c)))
					if overlaps_player(pose):
						break
					if previews.size()<=run_cells.size():
						var extra := ghost.duplicate()
						add_child(extra)
						previews.append(extra)
					var preview = previews[run_cells.size()]
					preview.global_transform = pose
					preview.show()
					run_cells.append(c)
					c += step
		hint += "   F  "+("Fill row (%d)" % (run_cells.size()+1) if fill else "Single panel")
	elif tool==Ship.FLOOR and not boat:
		hint += "   Chevron points to bow"

func nearest_edge(delta: Vector3) -> int:
	if absf(delta.x)>absf(delta.z):
		return 1 if delta.x<0 else 3
	return 0 if delta.z<0 else 2

func overlaps_player(pose := ghost.global_transform) -> bool:
	var p: Vector3 = pose.affine_inverse()*player.global_position
	for item in Ship.parts(tool):
		if item[2]!=null and (item.size()<4 or not item[3]):
			continue
		var half: Vector3 = item[1]*.5
		var d: Vector3 = p-item[0]
		if tool==Ship.STAIRS:
			half = Vector3(.88,1.2,1.3)
		if absf(d.x)<half.x+.35 and absf(d.z)<half.z+.35 and d.y<half.y-.015 and d.y+1.8> -half.y:
			return true
	return false

func _physics_process(dt):
	player.on_ship_deck = false
	player.deck_in_reach = false
	if boat and world.crew.role!=0:
		reset()
	var enabled := active()
	hand.visible = enabled and building
	cross.visible = hand.visible
	ghost.hide()
	for preview in previews:
		preview.hide()
	hud.hide()
	near = false
	wheel = false
	if boat:
		boat.rudder = 0
		if steering or not enabled:
			set_sliding(false)
	if not hand.visible:
		mark(-1)
	if steering:
		anchor_helm()
		if enabled:
			boat.throttle = clampf(boat.throttle+dt*Input.get_axis("move_back","move_forward")*.4,0,1)
			boat.rudder = Input.get_axis("move_right","move_left")
			var knots := Vector2(boat.linear_velocity.x,boat.linear_velocity.z).length()*1.94384
			hud.text = "%.1f kn    /    %d masts    /    %d%% canvas\nW / S   Sails      A / D   Steer      E   Leave wheel" % [knots,boat.sails,roundi(boat.throttle*100)]
			hud.show()
		return
	if not enabled:
		push_velocity = Vector3.ZERO
		return
	var can_push := false
	var grounded_hull := false
	if boat:
		var local := boat.to_local(player.position)
		var closest := 2.35
		for c in boat.decks:
			var distance := local.distance_to(Ship.point(c))
			var relative := local-Ship.point(c)
			if absf(relative.x)<=1.31 and absf(relative.z)<=1.31 and relative.y>=-.08 and relative.y<2.4:
				player.on_ship_deck = true
			near = near or distance<5
			if c.y==0 and distance<2.9:
				player.deck_in_reach = true
				player.deck_height = boat.to_global(Ship.point(c)).y
			if boat.fittings.get(c)==Ship.WHEEL and distance<closest and player.grounded and absf(local.y-Ship.point(c).y)<.45:
				wheel = true
				wheel_cell = c
				closest = distance
		grounded_hull = boat.freeze or (near and touching_shore())
		can_push = near and grounded_hull and standing_on_land()
		update_push(dt,can_push and Input.is_key_pressed(KEY_G))
	if building:
		swing = move_toward(swing,0,dt*4)
		hand.rotation.x = -.18-sin(PI*swing)*.85
		if removing:
			aim_remove()
			hud.text = "Remove    /    "+hint+"    /    X   Place"
		else:
			aim()
			hud.text = Ship.NAMES[tool]+"    /    "+hint+"    /    R   Rotate    RMB   Undo    B   Stow"
		hud.show()
	elif near:
		hud.text = "Tab   Build"
		hud.show()
	if near:
		var info := "Afloat"
		if grounded_hull:
			info = "G   Push" if can_push else "Stand on shore to push"
		if wheel:
			info = "E   Take the wheel"
		elif player.swimming and player.deck_in_reach:
			info = "Space   Climb at an open edge"
		hud.text += "\n%d kg    /    %s    /    %s" % [boat.mass,"Sealed" if boat.sealed else "Open raft",info]

func standing_on_land() -> bool:
	if player.on_ship_deck or player.swimming or player.is_flying() or not player.grounded or not player.is_on_floor():
		return false
	# Check the surface underfoot, including when standing on cargo or a rail.
	var feet: Vector3 = player.global_position
	var query := PhysicsRayQueryParameters3D.create(feet+Vector3.UP*.1,feet+Vector3.DOWN*.4,1,[player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return hit.get("collider") is StaticBody3D

func touching_shore() -> bool:
	for body in boat.get_colliding_bodies():
		if body is StaticBody3D:
			return true
	return false

func set_sliding(sliding: bool):
	var material := boat.physics_material_override
	var friction := .015 if sliding else 1.
	if not is_equal_approx(material.friction,friction):
		material.friction = friction

func update_push(dt: float,held: bool):
	var factor := pow(480./maxf(boat.mass,480.),.32)
	var goal: Vector3 = -player.global_basis.z*3.6*factor if held else Vector3.ZERO
	if not boat.freeze:
		set_sliding(held)
		# A returning ship keeps its pitch, roll and buoyancy while sliding off the beach.
		if held:
			boat.throttle = 0.
			var horizontal := boat.linear_velocity*Vector3(1,0,1)
			var change := horizontal.move_toward(goal,dt*5.*factor)-horizontal
			boat.apply_central_impulse(change*boat.mass)
		return
	push_velocity = push_velocity.move_toward(goal,dt*(3.4*factor if held else 3.8))
	if not push_velocity.is_zero_approx():
		push(push_velocity*dt)

func push(delta: Vector3):
	var next := boat.position+delta
	var high := -INF
	for probe in boat.probes:
		high = maxf(high,ground(next+boat.basis*probe))
	if high>boat.position.y-.25:
		push_velocity = Vector3.ZERO
		return
	next.y = maxf(high+.42,.32)
	boat.position = next
	if high<-.25:
		boat.freeze = false
		boat.linear_velocity = delta/get_physics_process_delta_time()
		push_velocity = Vector3.ZERO
