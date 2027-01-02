extends Node
# Only the host changes ownership. Peers request a pickup by its stable cell
# and sample ID, never by supplying item data, counts or positions.
const Bag := preload("res://inventory.gd")
const REACH := 3.25
var crew
var bag: Bag
var packs := {}
var ground := {}
var collected := {}
var cells := {}
var drops := {}
var serial := 0
var models := {}
var islands := {}
var held_model: Node3D
var equipped := ""
var swing := 0.
var pending := false
const Ensign = preload("res://ensign.gd")
const Ship = preload("res://ship.gd")

func _ready() -> void:
	crew = get_parent()
	bag = crew.inventory
	bag.craft.connect(func(i): command(Bag.MAKE,i,""))
	bag.transfer.connect(request)
	bag.portion.connect(move_portion)
	bag.sort_requested.connect(sort_pack)

func reset() -> void:
	for entry in ground.values():
		entry.model.queue_free()
	ground.clear()
	cells.clear()
	islands.clear()
	pending = false
	collected.clear()
	drops.clear()
	packs.clear()
	bag.reset()

func populate(cell: Vector2i,land: Node3D,data,palms: MultiMesh,hardwood: MultiMesh) -> void:
	var island := preload("res://harvest.gd").new()
	island.setup(cell,land,data,palms,hardwood,collected)
	islands[cell] = island
	# Only the stick half of the old scatter remains. Stones come directly
	# from the geological shells generated for this island.
	var points: Array = data.pickups.slice(1,data.pickups.size(),2)
	if cell==Vector2i.ZERO:
		# The landing terrace is level and cleared of outcrops.
		for offset in [Vector3.RIGHT,Vector3.FORWARD]:
			points.push_front(data.spawn+offset*2.)
	cells[cell] = []
	for block in data.geology.loose:
		var key := "%d:%d:stone:%d" % [cell.x,cell.y,block]
		if collected.has(key):
			continue
		var surface: MeshInstance3D = crew.world.add_geology(land,data.geology.loose[block])
		var pos: Vector3 = land.position+data.stones[block].origin
		cells[cell].append(key)
		ground[key] = {"item":Bag.ROCK,"model":surface,"pos":pos}
	for i in points.size():
		var key := "%d:%d:stick:%d" % [cell.x,cell.y,i]
		if collected.has(key):
			continue
		var pos: Vector3 = land.position+points[i]
		cells[cell].append(key)
		spawn_item(key,Bag.STICK,pos,pos)

func unload_cell(cell: Vector2i) -> void:
	for key in cells.get(cell,[]):
		remove_item(key)
	cells.erase(cell)
	islands.erase(cell)

func welcome(id: int) -> void:
	var pack := []
	for i in Bag.TOTAL:
		pack.append({})
	pack[0] = Bag.BOTTLE
	packs[id] = pack
	update_pack.rpc_id(id,crew.round_id,pack,{})
	sync_collected.rpc_id(id,crew.round_id,collected.keys())
	for key in drops:
		var entry = ground[key]
		update_ground.rpc_id(id,crew.round_id,key,entry.item,entry.pos,entry.pos)

@rpc("authority","call_remote","reliable")
func sync_collected(generation: int, keys: Array) -> void:
	if generation==crew.round_id:
		for key in keys:
			collected[key] = true
			remove_item(key,false)

func request(source: int,target: int) -> void:
	command(source,target,"")

func take(key: String) -> void:
	command(Bag.TAKE,0,key)

func sort_pack() -> void:
	command(Bag.SORT,0,"")

func move_portion(source: int,target: int,count: int) -> void:
	command(source,target,"",count)

func command(source: int,target: int,key: String,amount := 0) -> void:
	if crew.role==crew.CLIENT:
		move_item.rpc_id(1,crew.round_id,source,target,key,amount)
	else:
		move_for(1,source,target,key,amount)

@rpc("any_peer","call_remote","reliable")
func move_item(generation: int, source: int, target: int, key: String, amount: int) -> void:
	var id := multiplayer.get_remote_sender_id()
	if crew.role==crew.HOST and generation==crew.round_id and packs.has(id):
		move_for(id,source,target,key,amount)

func move_for(id: int, source: int, target: int, key: String, amount := 0) -> void:
	var pawn: Node3D = crew.me if id==1 else crew.remotes[id]
	var pack: Array = bag.items+bag.hotbar if id==1 else packs[id]
	var gain := {}
	var bonus := {}
	if source==Bag.MAKE:
		if target<0 or target>=Bag.TOOLS.size():
			return
		gain = Bag.TOOLS[target]
		var trial := pack.duplicate()
		for label in Bag.cost(target):
			var need: int = Bag.cost(target)[label]
			for i in trial.size():
				if trial[i].get("name")!=label:
					continue
				var n: int = trial[i].get("count",1)
				var use := mini(need,n)
				trial[i] = {} if n==use else counted(trial[i],n-use)
				need-=use
				if need==0:
					break
			if need>0:
				return
		if not store_item(trial,gain):
			report_full(id)
			return
		pack.assign(trial)
	elif source==Bag.HARVEST:
		if target<0 or target>=Bag.BAR:
			return
		var entry := {}
		for island in islands.values():
			if island.keys.has(key):
				entry = island.keys[key]
				break
		if entry.is_empty() or pack[Bag.PACK+target].get("name")!=("Axe" if entry.tree else "Pickaxe"):
			return
		if pawn.position.distance_to(entry.pos)>REACH+entry.get("radius",1.5)+1.:
			return
		gain = counted(Bag.WOOD,3) if entry.tree else counted(Bag.ROCK,3)
		if entry.tree:
			bonus = counted(Bag.STICK,3)
		elif entry.ore:
			bonus = counted(Bag.ORE,2)
		var trial := pack.duplicate()
		if not store_item(trial,gain) or (not bonus.is_empty() and not store_item(trial,bonus)):
			report_full(id)
			return
		pack.assign(trial)
		publish(key,{},Vector3.ZERO,Vector3.ZERO)
	elif source==Bag.SORT:
		organize(pack)
	elif source==Bag.TAKE:
		if not ground.has(key) or pawn.position.distance_to(ground[key].pos)>REACH:
			return
		gain = ground[key].item
		if not store_item(pack,gain):
			if id==1:
				bag.notify_player("Inventory full")
			else:
				full.rpc_id(id)
			return
		publish(key,{},Vector3.ZERO,Vector3.ZERO)
	elif source<0 or source>=Bag.TOTAL or target<Bag.DROP or target>=Bag.TOTAL or source==target or pack[source].is_empty():
		return
	else:
		var item: Dictionary = pack[source]
		var available: int = item.get("count",1)
		if amount<0 or amount>available:
			return
		var partial := amount>0 and amount<available
		var remainder := {}
		if partial:
			if not item.get("stack",false):
				return
			remainder = counted(item,available-amount)
			item = counted(item,amount)
		if target==Bag.DROP:
			var location := landing(pawn)
			if not location.is_finite():
				if id==1:
					no_ground()
				else:
					no_ground.rpc_id(id)
				return
			serial+=1
			publish("drop:%d"%serial,item,location,pawn.position+Vector3.UP*1.25)
		elif matches_stack(item,pack[target]):
			pack[target] = combine(item,pack[target])
		elif pack[target].is_empty() or not partial:
			if not partial:
				remainder = pack[target]
			pack[target] = item
		else:
			return
		pack[source] = remainder
	if id==1:
		update_pack(crew.round_id,pack,gain,bonus)
	else:
		update_pack.rpc_id(id,crew.round_id,pack,gain,bonus)

func counted(item: Dictionary,count: int) -> Dictionary:
	var result := item.duplicate()
	if count==1:
		result.erase("count")
	else:
		result.count = count
	return result

func matches_stack(a: Dictionary,b: Dictionary) -> bool:
	return a.get("stack",false) and a.name==b.get("name","")

func combine(a: Dictionary,b: Dictionary) -> Dictionary:
	var result := a.duplicate()
	result.count = a.get("count",1)+b.get("count",1)
	return result

func store_item(pack: Array,item: Dictionary) -> bool:
	var empty := -1
	for i in pack.size():
		if matches_stack(item,pack[i]):
			pack[i] = combine(item,pack[i])
			return true
		if empty<0 and pack[i].is_empty():
			empty = i
	if empty<0:
		return false
	pack[empty] = item
	return true

func priority(item: Dictionary) -> int:
	if item.get("category","") in ["Quest","Valuable"]:
		return 0
	return 1 if item.has("use") else 2

func organize(pack: Array) -> void:
	var merged := []
	for item in pack.slice(0,Bag.PACK):
		if not item.is_empty():
			merged.append({})
			store_item(merged,item)
	merged = merged.filter(func(item): return not item.is_empty())
	merged.sort_custom(func(a,b):
		if priority(a)==priority(b):
			return a.name<b.name
		return priority(a)<priority(b))
	for i in Bag.PACK:
		pack[i] = merged[i] if i<merged.size() else {}

@rpc("authority","call_remote","reliable")
func full() -> void:
	if bag.visible and bag.page==Bag.CRAFT:
		bag.notify_player("Inventory full. Free a slot to craft this item.")
		bag.queue_redraw()
		return
	bag.notify_player("Inventory full")

@rpc("authority","call_remote","reliable")
func no_ground() -> void:
	if bag.visible:
		bag.show_text("Cannot drop here","Move closer to solid ground.")

@rpc("authority","call_remote","reliable")
func update_pack(generation: int, pack: Array,gain: Dictionary,bonus := {}) -> void:
	if generation!=crew.round_id:
		return
	bag.items.assign(pack.slice(0,Bag.PACK))
	bag.hotbar.assign(pack.slice(Bag.PACK))
	for item in [gain,bonus]:
		if not item.is_empty():
			bag.notify_player("+%d %s" % [item.get("count",1),item.name])
	bag.queue_redraw()
	bag.hud.queue_redraw()

func publish(key: String,item: Dictionary,pos: Vector3,start: Vector3) -> void:
	update_ground(crew.round_id,key,item,pos,start)
	for id in packs:
		update_ground.rpc_id(id,crew.round_id,key,item,pos,start)

@rpc("authority","call_remote","reliable")
func update_ground(generation: int,key: String,item: Dictionary,pos: Vector3,start: Vector3) -> void:
	if generation!=crew.round_id:
		return
	if item.is_empty():
		if not key.begins_with("drop:"):
			collected[key] = true
		drops.erase(key)
		remove_item(key)
		refresh_nearby()
	else:
		drops[key] = true
		spawn_item(key,item,pos,start)

func remove_item(key: String,animate := true) -> void:
	for island in islands.values():
		if island.keys.has(key):
			island.remove(key,animate)
			break
	if ground.has(key):
		ground[key].model.queue_free()
		ground.erase(key)
	if bag.nearby==key:
		bag.nearby = ""
		bag.show_collect = false
		bag.hud.queue_redraw()

func landing(pawn: Node3D) -> Vector3:
	var space := pawn.get_world_3d().direct_space_state
	var start := pawn.position+Vector3.UP*1.25
	for distance in [1.65,1.,.5]:
		var end: Vector3 = start-pawn.global_basis.z*distance
		if not space.intersect_ray(PhysicsRayQueryParameters3D.create(start,end,1)).is_empty():
			continue
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(end,end-Vector3.UP*3.,1))
		if not hit.is_empty() and hit.normal.y>.65:
			return hit.position
	return Vector3.INF

func report_full(id: int):
	if id==1:
		full()
	else:
		full.rpc_id(id)

func _unhandled_input(event: InputEvent):
	if event is InputEventMouseButton and event.pressed and event.button_index==MOUSE_BUTTON_LEFT and Input.mouse_mode==Input.MOUSE_MODE_CAPTURED and can_work():
		pending = true

func can_work() -> bool:
	var yard = crew.world.yard
	return crew.world.spawned and not crew.panel.visible and not bag.visible and not yard.building and not yard.steering and not yard.climbing

func update_tool(dt: float):
	var camera := get_viewport().get_camera_3d()
	if not camera:
		return
	var item := bag.hotbar[bag.selected]
	var label: String = item.get("name","") if can_work() and item.get("category") in ["Tool","Flag"] else ""
	if equipped!=label:
		equipped = label
		if held_model:
			held_model.queue_free()
			held_model = null
		if label:
			held_model = model_for(item)
			camera.add_child(held_model)
			held_model.scale = Vector3.ONE*.65
	swing = maxf(0.,swing-dt)
	if pending and label and swing==0.:
		swing = .42
		strike(camera,label)
	pending = false
	if held_model:
		var arc := sin(swing*PI/.42)
		held_model.position = Vector3(.31-.15*arc,-.34,-.55)
		held_model.rotation = Vector3(-.28-arc*1.25,.55,-.22)

func strike(camera: Camera3D,label: String):
	if label=="Shovel":
		bag.notify_player("Digging is not available yet")
		return
	var start := camera.global_position
	var end := start-camera.global_basis.z*REACH
	var hit := camera.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(start,end,1,[crew.me.get_rid()]))
	if not hit.is_empty():
		end = hit.position
	if label=="Flag":
		var boat: Ship = crew.world.yard.boat
		if not boat or hit.get("collider")!=boat or crew.role==crew.CLIENT:
			return
		var owner_node := boat.shape_owner_get_owner(boat.shape_find_owner(hit.shape))
		for part in boat.pieces:
			if part.kind in Ship.MASTS and owner_node in part.nodes and Ensign.hoist(part.nodes[0],Ship.mast_scale(part.kind)):
				bag.hotbar[bag.selected] = {}
				bag.hud.queue_redraw()
				return
		return
	for island in islands.values():
		var entry: Dictionary = island.aimed_tree(start,end) if label=="Axe" else (island.struck(hit) if not hit.is_empty() else {})
		if not entry.is_empty():
			command(Bag.HARVEST,bag.selected,entry.key)
			return

func _physics_process(_dt: float) -> void:
	update_tool(_dt)
	bag.hud.visible = crew.world.spawned and not crew.panel.visible and not bag.visible
	refresh_nearby()

func refresh_nearby() -> void:
	var nearest := ""
	var limit := REACH
	for key in ground:
		var distance: float = crew.me.position.distance_to(ground[key].pos)
		if distance<limit:
			nearest = key
			limit = distance
	bag.nearby = nearest
	var yard = crew.world.yard
	var show_prompt: bool = not nearest.is_empty() and not yard.wheel and not yard.steering and not yard.building
	if bag.show_collect!=show_prompt:
		bag.show_collect = show_prompt
		bag.hud.queue_redraw()


func model_for(item: Dictionary) -> Node3D:
	if not models.has(item.name):
		models[item.name] = build_model(item)
	var model := Node3D.new()
	for part in models[item.name]:
		var visual := MeshInstance3D.new()
		visual.mesh = part[0]
		visual.position = part[1]
		visual.rotation.z = part[2]
		visual.visibility_range_end = 72.
		model.add_child(visual)
	return model

func spawn_item(key: String,item: Dictionary,pos: Vector3,start: Vector3) -> void:
	var model := model_for(item)
	model.rotation.y = float(hash(key)%628)*.01
	add_child(model)
	model.position = start
	if start!=pos:
		model.create_tween().tween_method(func(t: float):
			model.position = start.lerp(pos,t)+Vector3.UP*1.65*t*(1.-t),0.,1.,.42)
	ground[key] = {"item":item,"model":model,"pos":pos}

func build_model(item: Dictionary) -> Array:
	var parts := []
	match item.name:
		"Pickaxe","Shovel","Axe","Flag":
			parts.append(segment(.72,.027,.023,"894920",Vector3(0,.38,0),0.))
			if item.name=="Flag":
				var cloth := PlaneMesh.new()
				cloth.orientation = PlaneMesh.FACE_Z
				cloth.size = Vector2(.53,.30)
				var print_mat := StandardMaterial3D.new()
				print_mat.albedo_texture = Ensign.print_texture()
				print_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
				cloth.material = print_mat
				parts.append([cloth,Vector3(-.265,.57,0),0.])
			elif item.name=="Pickaxe":
				for side in [-1,1]:
					parts.append(segment(.27,.058,.005,"71848b",Vector3(side*.12,.625,0),-side*1.83))
			else:
				var blade := BoxMesh.new()
				blade.material = finish("88969a")
				if item.name=="Shovel":
					blade.size = Vector3(.22,.26,.045)
					parts.append([blade,Vector3(0,.76,0),0.])
				else:
					blade.size = Vector3(.26,.155,.07)
					parts.append([blade,Vector3(-.072,.66,0),.17])
					parts.append(segment(.213,.056,.047,"bec9cb",Vector3(-.195,.64,0),.17))
		"Wood":
			parts.append(segment(.68,.128,.112,"693419",Vector3(0,.13,0),PI*.5))
			parts.append(segment(.69,.105,.098,"d09a5b",Vector3(0,.13,0),PI*.5))
		"Rock","Ore":
			var stone := SphereMesh.new()
			stone.radial_segments = 7
			stone.rings = 3
			stone.radius = .165
			stone.height = .207
			stone.material = finish("78736b" if item.name=="Rock" else "c07721")
			parts.append([stone,Vector3(0,.067,0),.13])
		"Stick":
			parts.append(segment(.71,.035,.022,"774325",Vector3(0,.04,0),PI*.5))
			parts.append(segment(.25,.021,.013,"875330",Vector3(-.13,.098,0),PI*.34))
			parts.append(segment(.024,.025,.023,"deb77d",Vector3(.35,.04,0),PI*.5))
		_:
			parts.append(segment(.24,.085,.085,"287362",Vector3(0,.12,0),0.))
			parts.append(segment(.07,.085,.035,"287362",Vector3(0,.275,0),0.))
			parts.append(segment(.10,.035,.035,"346e5c",Vector3(0,.36,0),0.))
			parts.append(segment(.045,.032,.036,"bd8143",Vector3(0,.43,0),0.))
			parts.append(segment(.118,.086,.086,"f3d28c",Vector3(0,.13,0),0.))
			parts.append(segment(.018,.087,.087,"973718",Vector3(0,.13,0),0.))
	return parts

func finish(color: String) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(color)
	return mat

func segment(length: float,bottom: float,top: float,color: String,pos: Vector3,angle: float) -> Array:
	var shape := CylinderMesh.new()
	shape.radial_segments = 10
	shape.bottom_radius = bottom
	shape.top_radius = top
	shape.height = length
	shape.material = finish(color)
	return [shape,pos,angle]
