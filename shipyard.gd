extends Node3D

const Ship = preload("res://ship.gd")
const REACH := 7.5
var boat: Ship
var building := false
var tool := 0
var side := 0
var ghost: MeshInstance3D
var original_mesh: Mesh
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
var climbing := false
var full_hull := false
var level := 0
var net_anchor := Vector3.ZERO
var net_out := Vector3.ZERO
var net_drop := 0.
var preview_net_pose := Transform3D.IDENTITY
var cost := 0
var reuse := 0
var raised := 0.
var route: Array[Vector3] = []
var leaving := false
var path_time := 0.
var climb_start := Vector3.ZERO

var pending_hull := []
var hull_preview := MeshInstance3D.new()
var preview_revision := -1
var run_cells := []
var previews := []
var batches := []
@onready var world = get_parent()
@onready var player = world.get_node("Player")
@onready var ocean = world.get_node("Ocean")

func _ready():
	add_child(hull_preview)
	var tint := StandardMaterial3D.new()
	tint.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	tint.albedo_color = Color(.18,.94,.76,.4)
	tint.cull_mode = BaseMaterial3D.CULL_DISABLED
	tint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	hull_preview.material_override = tint
	hull_preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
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
	preview_revision = -1
	pending_hull.clear()
	tool = wrapi(index,0,Ship.NAMES.size())
	if ghost:
		ghost.queue_free()
	ghost = Ship.model(tool,true)
	original_mesh = ghost.mesh
	add_child(ghost)
	ghost.hide()
	permitted = false

func reset():
	climbing = false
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
	if climbing or steering or world.crew.role!=0:
		return
	building = true
	full_hull = world.crew.inventory.round_hull
	fill = false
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
	if not active() or steering or climbing:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k = event.keycode
		if building and k==KEY_ESCAPE:
			stow()
		elif building and k==KEY_R:
			side = (side+1)%4
			permitted = false
		elif building and k==KEY_H and tool==Ship.HULL:
			full_hull = not full_hull
			world.crew.inventory.round_hull = full_hull
			fill = false
			permitted = false
		elif building and k==KEY_F and (tool==Ship.RAIL or (tool==Ship.HULL and not full_hull)):
			fill = not fill
			permitted = false
		else:
			return
	elif event is InputEventMouseButton and event.pressed and building:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if removing: delete_target()
				else: place()
			MOUSE_BUTTON_RIGHT: stow()
	else:
		return
	get_viewport().set_input_as_handled()

func stow():
	building = false
	permitted = false
	mark(-1)
	ghost.hide()
	hull_preview.hide()
	hand.hide()
	cross.hide()
	hud.hide()
	for preview in previews:
		preview.hide()

func undo():
	if not boat or not near or removing:
		return
	if boat.pieces.size()>1:
		if batches.is_empty():
			return
		var count: int = batches.pop_back()
		var previous := boat.position.y
		for i in count:
			boat.undo()
		follow_deck(previous)
	elif boat.freeze:
		boat.queue_free()
		boat = null
		batches.clear()
	permitted = false

func follow_deck(previous: float):
	if player.on_ship_deck:
		player.position.y += boat.position.y-previous
		player.reset_physics_interpolation()

# Prototype recipes are denominated in sticks. Only actual payments are refundable.
func settle(amount: int) -> bool:
	if amount==0:
		return true
	var bag = world.crew.inventory
	var loot = world.crew.loot
	var pack: Array = (bag.items+bag.hotbar).duplicate(true)
	if amount<0:
		if not loot.store_item(pack,loot.counted(bag.STICK,-amount)):
			bag.notify_player("Make room for returned sticks")
			return false
	else:
		for i in pack.size():
			if pack[i].get("name")!="Stick":
				continue
			var n: int = pack[i].get("count",1)
			var used := mini(n,amount)
			amount -= used
			pack[i] = {} if used==n else loot.counted(pack[i],n-used)
			if amount==0:
				break
		if amount>0:
			bag.notify_player("Need %d more sticks" % amount)
			return false
	loot.update_pack(world.crew.round_id,pack,{})
	return true

func place():
	if not building or not permitted or (not boat and tool!=Ship.FLOOR):
		return
	if hull_preview.visible and pending_hull.size()>0:
		if preview_revision!=boat.revision:
			return
		if level==0 and inside_preview():
			return
		var previous := boat.position.y
		var paid := {}
		for id in pending_hull:
			paid[id] = section_price(boat.outline(level),id) if world.charge_ship_materials else 0
		if not settle((cost if world.charge_ship_materials else 0)-reuse):
			return
		boat.fit_layer(level,paid)
		follow_deck(previous)
		batches.clear()
		swing = 1.
		permitted = false
		return
	if not ghost.visible:
		return
	var price := 0
	if world.charge_ship_materials:
		price = 3 if tool==Ship.NET else (4 if tool==Ship.HULL else 0)
		if tool==Ship.HULL and boat.layers.has(cell.y):
			price = section_price(boat.outline(cell.y),Ship.key(cell,snap))
	if not settle(price*(run_cells.size()+1)):
		return
	if tool==Ship.NET:
		boat.install_net(cell,snap,net_anchor,net_out,net_drop,price)
		permitted = false
		return
	if replace_starter and tool==Ship.FLOOR and boat:
		boat.queue_free()
		boat = null
		replace_starter = false
	if not boat:
		boat = Ship.new()
		boat.ocean = ocean
		add_child(boat)
		boat.global_transform = ghost.global_transform
		snap = 0
	if tool==Ship.WHEEL:
		snap = 0
	var old_height := boat.position.y
	boat.install(cell,tool,snap)
	boat.pieces.back().paid = price
	for c in run_cells:
		boat.install(c,tool,snap)
		boat.pieces.back().paid = price
	follow_deck(old_height)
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
		boat.pieces[marked].nodes[0].show()
		boat.pieces[marked].nodes[0].material_overlay = highlight

func aim_remove():
	hint = "Aim at a ship piece"
	var eye: Vector3 = player.camera.global_position
	var ray: Vector3 = -player.camera.global_basis.z
	var query := PhysicsRayQueryParameters3D.create(eye,eye+ray*REACH,5,[player.get_rid()])
	query.collide_with_areas = true
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if boat and hit.get("collider") is Area3D:
		for i in boat.pieces.size():
			if hit.collider in boat.pieces[i].nodes:
				mark(i)
				hint = "Click to remove climbing net"
				return
	if boat and hit.get("collider")==boat:
		var shape := boat.shape_owner_get_owner(boat.shape_find_owner(hit.shape))
		shape = shape.get_meta("panel",shape)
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
	if not settle(-boat.pieces[marked].get("paid",0)):
		return
	var index := marked
	mark(-1)
	batches.clear()
	if boat.pieces.size()==1:
		boat.queue_free()
		boat = null
		push_velocity = Vector3.ZERO
	else:
		var previous := boat.position.y
		boat.remove_piece(index)
		follow_deck(previous)
	swing = 1.

# Search outwards from the beach, keeping the stern nearest the player.
func launch_starter(beach: Vector3) -> float:
	var outward := Vector2(beach.x,beach.z).normalized()
	if outward.is_zero_approx():
		outward = Vector2.RIGHT
	for distance in range(12,401,3):
		for k in 24:
			var dir := outward.rotated(ceilf(k*.5)*PI/12.*(-1 if k%2 else 1))
			var center := Vector2(beach.x,beach.z)+dir*distance
			if ocean.bed_height(center)>-4.:
				continue
			var clear := true
			for z in range(-8,17,2):
				for x in range(-4,5,2):
					if ocean.bed_height(center+dir*z+dir.orthogonal()*x)>-3.4:
						clear = false
						break
				if not clear:
					break
			if not clear:
				continue
			var yaw := atan2(-dir.x,-dir.y)
			boat = Ship.new()
			boat.ocean = ocean
			add_child(boat)
			boat.rotation.y = yaw
			boat.position = Vector3(center.x,1.4,center.y)
			for z in range(-2,3):
				for x in range(-1,2):
					boat.install(Vector3i(x,0,z),Ship.FLOOR,0,false)
			boat.install(Vector3i.FORWARD,Ship.MAST,0,false)
			boat.install(Vector3i.BACK,Ship.WHEEL,0)
			boat.fit_layer(0,{})
			for part in boat.pieces:
				if part.kind==Ship.HULL and part.side==2 and part.cell.x==0:
					var mount := boat.mount_for(part,boat.form.stern_point)
					boat.install_net(part.cell,2,mount[0],mount[1],mount[0].y+boat.hull_depth+1.,0)
					break
			boat.settling = false
			boat.freeze = false
			boat.set_meta("starter_revision",boat.revision)
			return yaw
	return world.landing_yaw

func ground(p: Vector3) -> float:
	return ocean.bed_height(Vector2(p.x,p.z))

func section_price(loft, id: Vector4i) -> int:
	return maxi(1,ceili(loft.panel_lengths[id]*1.45))

func inside_preview() -> bool:
	if player.on_ship_deck:
		return false
	var local := boat.to_local(player.position)
	for station in boat.outline(0).sections:
		if absf(local.z-station.z)<.72 and absf(local.x-station.mid)<station.half+.45:
			return true
	return false

func preview_hull(target := 0):
	if preview_revision!=boat.revision or level!=target:
		level = target
		preview_revision = boat.revision
		pending_hull.clear()
		cost = 0
		reuse = 0
		for child in hull_preview.get_children():
			hull_preview.remove_child(child)
			child.queue_free()
		var loft := boat.outline(level)
		if boat.layers.has(level) and loft.panels.keys().all(func(id): return boat.edges.get(id)==Ship.HULL):
			hint = "Deck already rounded"
			preview_revision = -1
			return
		for part in boat.pieces:
			if part.cell.y!=level:
				continue
			if part.kind in [Ship.NET,Ship.RAIL]:
				hint = "Remove nets or rails on this deck first"
				preview_revision = -1
				return
			if part.kind==Ship.HULL:
				reuse += part.paid
		hull_preview.mesh = loft.mesh
		for id in loft.panels:
			pending_hull.append(id)
			cost += section_price(loft,id)
			var preview := MeshInstance3D.new()
			preview.mesh = loft.panels[id]
			preview.material_override = hull_preview.material_override
			preview.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			hull_preview.add_child(preview)
	if level==0:
		var loft := boat.outline(level)
		raised = boat.ground_height(boat.position,loft) if boat.freeze else maxf(boat.position.y,boat.clearance_at(boat.position,loft))
	hull_preview.global_transform = boat.global_transform.translated_local(Vector3.UP*level*Ship.STEP.y)
	if level==0:
		hull_preview.position.y = raised
	hull_preview.show()
	if level==0 and inside_preview():
		hint = "Step clear of the hull or stand on deck"
		return
	permitted = true
	hint = "Deck %d   /   %d sections   /   H  Straight" % [level+1,pending_hull.size()]
	if world.charge_ship_materials:
		hint += "   /   %d paid   /   %s %d sticks" % [reuse,"Need" if cost>=reuse else "Return",absi(cost-reuse)]

func aim_net(hit: Dictionary):
	hint = "Aim at a hull side"
	if not boat or hit.get("collider")!=boat:
		return
	var shape := boat.shape_owner_get_owner(boat.shape_find_owner(hit.shape))
	var owner_panel = shape.get_meta("panel",shape)
	for part in boat.pieces:
		if part.kind!=Ship.HULL or owner_panel not in part.nodes:
			continue
		cell = part.cell
		snap = part.side
		if boat.nets.has(Ship.key(cell,snap)):
			hint = "Net already fitted"
			return
		if boat.layers.has(part.cell.y+1) and boat.decks.has(part.cell+Vector3i.UP):
			hint = "Use the exposed deck above"
			return
		var mount := boat.mount_for(part,boat.to_local(hit.position))
		net_anchor = mount[0]
		net_out = mount[1]
		net_drop = maxf(3.,net_anchor.y+boat.hull_depth+.55)
		var pose := boat.net_pose(net_anchor,net_out,net_drop)
		ghost.global_transform = boat.global_transform*pose
		if not ghost.get_child_count() or pose!=preview_net_pose:
			for previous in ghost.get_children():
				ghost.remove_child(previous)
				previous.queue_free()
			var ties := boat.net_fixings(cell,snap,pose)
			ties.material_override = ghost.material_override
			ties.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			ghost.add_child(ties)
			preview_net_pose = pose
		ghost.material_override.albedo_color = Color(.2,1.,.8,.8)
		ghost.show()
		permitted = true
		hint = "Click to hang" + ("   /   3 sticks" if world.charge_ship_materials else "")
		return

var replace_starter := false

func aim():
	replace_starter = false
	if ghost.mesh!=original_mesh:
		ghost.mesh = original_mesh
	run_cells.clear()
	var eye: Vector3 = player.camera.global_position
	var ray: Vector3 = -player.camera.global_basis.z
	var query := PhysicsRayQueryParameters3D.create(eye,eye+ray*REACH,1,[player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	permitted = false
	ghost.hide()
	hint = "Aim at dry ground" if not boat else "Aim at a deck edge or support"
	snap = side
	if tool==Ship.NET:
		aim_net(hit)
		return
	if boat and tool==Ship.HULL and full_hull and not fill:
		hint = "Aim at a deck   /   H  Straight"
		if hit.get("collider")==boat:
			var shape := boat.shape_owner_get_owner(boat.shape_find_owner(hit.shape))
			var target := int(shape.get_meta("level",roundi((shape.position.y+.2)/Ship.STEP.y)))
			if boat.decks.keys().any(func(c): return c.y==target):
				preview_hull(target)
		return
	replace_starter = boat and tool==Ship.FLOOR and not near and not hit.is_empty() and hit.collider!=boat and boat.get_meta("starter_revision",-1)==boat.revision
	if not boat or replace_starter:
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
				var anchor := Ship.point(part.cell)+Vector3.UP*(Ship.POST_HEIGHT-.12)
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
	if tool==Ship.HULL and boat and boat.layers.has(cell.y) and permitted:
		var loft := boat.outline(cell.y)
		ghost.mesh = loft.panels[Ship.key(cell,snap)]
		ghost.global_transform = boat.global_transform.translated_local(Vector3.UP*cell.y*Ship.STEP.y)
		hint = "Repair rounded section"
		return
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
	elif replace_starter:
		hint += "   /   Replaces test boat"
	elif tool==Ship.FLOOR and not boat:
		hint += "   Chevron points to bow"

func nearest_edge(delta: Vector3) -> int:
	if absf(delta.x)>absf(delta.z):
		return 1 if delta.x<0 else 3
	return 0 if delta.z<0 else 2

func overlaps_player(pose := ghost.global_transform) -> bool:
	var p: Vector3 = pose.affine_inverse()*player.global_position
	for item in Ship.parts(tool):
		var half: Vector3 = item[1]*.5
		var d: Vector3 = p-item[0]
		if tool==Ship.STAIRS:
			half = Vector3(.88,Ship.STEP.y*.5,Ship.RUN*.5)
		if absf(d.x)<half.x+.35 and absf(d.z)<half.z+.35 and d.y<half.y-.015 and d.y+1.8> -half.y:
			return true
	return false

func begin_climb(local: Vector3,top: Vector3,outward: Vector3,exit_ship: bool):
	climbing = true
	leaving = exit_ship
	player.reset_motor()
	player.velocity = Vector3.ZERO
	route.clear()
	var high := top+Vector3.UP*.19
	if exit_ship:
		route.append(Vector3(local.x,high.y,local.z))
		route.append(high+outward*.94)
	else:
		var approach := top+outward*.49
		route.append(Vector3(approach.x,local.y,approach.z))
		route.append(high+outward*.49)
		route.append(high-outward*.93)
	climb_start = local
	path_time = 0.

func traverse(local: Vector3,dt: float) -> bool:
	if climbing:
		var target := route.front() as Vector3
		path_time += dt*3.7/maxf(.32,climb_start.distance_to(target))
		player.position = boat.to_global(climb_start.lerp(target,smoothstep(0.,1.,path_time)))
		if path_time>=1.:
			climb_start = route.pop_front()
			path_time = 0.
			if route.is_empty():
				climbing = false
				player.velocity = boat.linear_velocity
				if leaving:
					player.velocity += -player.global_basis.z*2.
		return true
	if building or player.is_flying():
		return false
	var forward: Vector3 = boat.basis.inverse()*-player.global_basis.z
	for net in boat.nets.values():
		var delta: Vector3 = local-net.anchor
		var dist: float = delta.dot(net.normal)
		if dist<-.12 or dist>1.35 or absf(delta.dot(net.normal.cross(Vector3.UP)))>.98 or delta.y>.15 or delta.y< -net.drop-1.:
			continue
		hud.text = "W or Space   Climb net"
		hud.show()
		if Input.is_action_pressed("jump") or (Input.is_action_pressed("move_forward") and forward.dot(net.normal)<-.2):
			begin_climb(local,net.anchor,net.normal,false)
		return true
	if not player.grounded and not (Input.is_action_just_pressed("jump") and player.velocity.y>0.):
		return false
	# Cast at waist height so a jump near a low wall vaults that wall.
	var eye: Vector3 = player.position+Vector3.UP*.58
	var query := PhysicsRayQueryParameters3D.create(eye,eye-player.global_basis.z*1.55,1,[player.get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.get("collider")!=boat:
		return false
	var shape := boat.shape_owner_get_owner(boat.shape_find_owner(hit.shape))
	var panel = shape.get_meta("panel",shape)
	for part in boat.pieces:
		if part.kind not in [Ship.HULL,Ship.RAIL] or panel not in part.nodes:
			continue
		if boat.decks.has(part.cell+Vector3i.UP):
			return false
		var mount := boat.mount_for(part,boat.to_local(hit.position))
		if forward.dot(mount[1])<.25:
			return false
		hud.text = "Space   Vault over side"
		hud.show()
		if Input.is_action_pressed("jump"):
			begin_climb(local,mount[0],mount[1],true)
		return true
	return false

func _physics_process(dt):
	player.on_ship_deck = false
	player.deck_in_reach = false
	if boat and world.crew.role!=0:
		reset()
	var enabled := active()
	hull_preview.hide()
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
			hud.text = "%.1f kn      /      %d%% sail      /      E  Leave wheel" % [knots,roundi(boat.throttle*100)]
			hud.show()
		return
	if not enabled:
		push_velocity = Vector3.ZERO
		return
	var can_push := false
	if boat:
		var local := boat.to_local(player.position)
		if traverse(local,dt):
			return
		var closest := 2.35
		for c in boat.decks:
			var distance := local.distance_to(Ship.point(c))
			var relative := local-Ship.point(c)
			if absf(relative.x)<=1.31 and absf(relative.z)<=1.31 and relative.y>=-.08 and relative.y<Ship.STEP.y:
				player.on_ship_deck = true
			near = near or distance<5 or (boat.freeze and Vector2(relative.x,relative.z).length()<4.5)
			if c.y==0 and distance<2.9 and not boat.form:
				player.deck_in_reach = true
				player.deck_height = boat.to_global(Ship.point(c)).y
			if boat.fittings.get(c)==Ship.WHEEL and distance<closest and player.grounded and absf(local.y-Ship.point(c).y)<.45:
				wheel = true
				wheel_cell = c
				closest = distance
		if boat.form:
			var aft := boat.form.stern_point
			near = near or local.distance_to(aft-Vector3.UP*1.5)<5
			var bow: Dictionary = boat.form.sections.front()
			near = near or local.distance_to(Vector3(bow.mid,0,bow.z))<5
		can_push = near and standing_on_land() and (boat.freeze or touching_shore())
		update_push(dt,can_push and Input.is_key_pressed(KEY_G))
	if building:
		swing = move_toward(swing,0,dt*4)
		hand.rotation.x = -.18-sin(PI*swing)*.85
		if removing:
			aim_remove()
			hud.text = hint
		else:
			aim()
			if tool==Ship.HULL and not full_hull and world.charge_ship_materials and permitted:
				var sticks := 4*(1+run_cells.size())
				if boat.layers.has(cell.y):
					sticks = section_price(boat.outline(cell.y),Ship.key(cell,snap))
				hint += "   /   %d sticks" % sticks
			if tool==Ship.HULL and not full_hull:
				hint += "    /    H  Round hull"
			hud.text = Ship.NAMES[tool]+"    /    "+hint
		hud.show()
	elif wheel:
		hud.text = "E   Take the wheel"
		hud.show()
	elif can_push:
		hud.text = "G   Push"
		hud.show()
	elif player.swimming and player.deck_in_reach:
		hud.text = "Space   Climb aboard"
		hud.show()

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
	if boat.settling:
		return
	var next := boat.position+delta
	var high := -INF
	for probe in boat.probes:
		high = maxf(high,ground(next+boat.basis*probe))
	if not boat.form and high>boat.position.y-boat.hull_depth+.17:
		push_velocity = Vector3.ZERO
		return
	if boat.form:
		next.y = boat.ground_height(next,boat.form)
		high = maxf(high,next.y-boat.hull_depth-.14)
	else:
		next.y = maxf(high+.42,.32)
	boat.position = next
	if high<-.25:
		boat.freeze = false
		boat.linear_velocity = delta/get_physics_process_delta_time()
		push_velocity = Vector3.ZERO
