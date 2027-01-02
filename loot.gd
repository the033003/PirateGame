extends Node
# Slot numbers span the pack, hotbar and one open bundle. Only the host
# changes ownership. Clients send slot numbers, never item data or positions.
const Bag := preload("res://inventory.gd")
const REACH := 3.25
var crew
var bag: Bag
var packs := {}
var bundles := {}
var serial := 0

func _ready() -> void:
	crew = get_parent()
	bag = crew.inventory
	bag.transfer.connect(request)

func reset() -> void:
	for entry in bundles.values():
		entry.model.queue_free()
	bundles.clear()
	packs.clear()
	bag.reset()

func welcome(id: int) -> void:
	var pack := []
	for i in Bag.BUNDLE:
		pack.append({})
	pack[0] = Bag.BOTTLE
	packs[id] = pack
	update_pack.rpc_id(id,crew.round_id,pack)
	for key in bundles:
		var entry = bundles[key]
		update_bundle.rpc_id(id,crew.round_id,key,entry.item,entry.pos,entry.pos)

func request(source: int, target: int, key: int) -> void:
	if crew.role==crew.CLIENT:
		move_item.rpc_id(1,crew.round_id,source,target,key)
	else:
		move_for(1,source,target,key)

@rpc("any_peer","call_remote","reliable")
func move_item(generation: int, source: int, target: int, key: int) -> void:
	var id := multiplayer.get_remote_sender_id()
	if crew.role==crew.HOST and generation==crew.round_id and packs.has(id):
		move_for(id,source,target,key)

func move_for(id: int, source: int, target: int, key: int) -> void:
	if source<0 or source>Bag.BUNDLE or target<Bag.DROP or target>Bag.BUNDLE or source==target:
		return
	var pawn: Node3D = crew.me if id==1 else crew.remotes[id]
	var pack: Array = bag.items+bag.hotbar if id==1 else packs[id]
	var touches_bundle := source==Bag.BUNDLE or target==Bag.BUNDLE
	if touches_bundle and (not bundles.has(key) or pawn.position.distance_to(bundles[key].pos)>REACH):
		return
	var item: Dictionary = bundles[key].item if source==Bag.BUNDLE else pack[source]
	if item.is_empty():
		return
	if target==Bag.DROP:
		if source==Bag.BUNDLE:
			return
		var location := landing(pawn)
		if not location.is_finite():
			if id==1:
				no_ground()
			else:
				no_ground.rpc_id(id)
			return
		serial+=1
		pack[source] = {}
		publish(serial,item,location,pawn.position+Vector3.UP*1.25)
	elif touches_bundle:
		var index := target if source==Bag.BUNDLE else source
		var other: Dictionary = pack[index]
		pack[index] = bundles[key].item
		publish(key,other,bundles[key].pos,bundles[key].pos)
	else:
		pack[source] = pack[target]
		pack[target] = item
	if id==1:
		update_pack(crew.round_id,pack)
	else:
		update_pack.rpc_id(id,crew.round_id,pack)

@rpc("authority","call_remote","reliable")
func no_ground() -> void:
	if bag.visible:
		bag.show_text("Cannot drop here","Move closer to solid ground.")

@rpc("authority","call_remote","reliable")
func update_pack(generation: int, pack: Array) -> void:
	if generation!=crew.round_id:
		return
	bag.items.assign(pack.slice(0,Bag.PACK))
	bag.hotbar.assign(pack.slice(Bag.PACK))
	bag.queue_redraw()
	bag.hud.queue_redraw()

func publish(key: int,item: Dictionary,pos: Vector3,start: Vector3) -> void:
	update_bundle(crew.round_id,key,item,pos,start)
	for id in packs:
		update_bundle.rpc_id(id,crew.round_id,key,item,pos,start)

@rpc("authority","call_remote","reliable")
func update_bundle(generation: int,key: int,item: Dictionary,pos: Vector3,start: Vector3) -> void:
	if generation!=crew.round_id:
		return
	if bag.bundle_id==key:
		bag.cargo = item
		bag.context = -1
		bag.dragging = -1
		if item.is_empty():
			bag.bundle_id = 0
		bag.queue_redraw()
	if item.is_empty():
		if bundles.has(key):
			bundles[key].model.queue_free()
			bundles.erase(key)
		if bag.nearby==key:
			bag.nearby = 0
			bag.hud.queue_redraw()
	elif bundles.has(key):
		bundles[key].item = item
	else:
		bundles[key] = {"item":item,"pos":pos,"model":make_bundle(start,pos)}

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

func _physics_process(_dt: float) -> void:
	bag.hud.visible = crew.world.spawned and not crew.panel.visible and not bag.visible
	var nearest := 0
	var limit := REACH
	for key in bundles:
		var distance: float = crew.me.position.distance_to(bundles[key].pos)
		if distance<limit:
			nearest = key
			limit = distance
	if bag.nearby!=nearest:
		bag.nearby = nearest
		bag.hud.queue_redraw()
	if bag.bundle_id and crew.me.position.distance_to(bundles[bag.bundle_id].pos)>REACH:
		crew.close_inventory()

func make_bundle(start: Vector3,pos: Vector3) -> Node3D:
	var pouch := Node3D.new()
	add_child(pouch)
	var sack := MeshInstance3D.new()
	sack.mesh = cloth_mesh()
	pouch.add_child(sack)
	var cord := StandardMaterial3D.new()
	cord.albedo_color = Color("57331b")
	for y in [.308,.328]:
		var loop := MeshInstance3D.new()
		var rope := TorusMesh.new()
		rope.inner_radius = .071
		rope.outer_radius = .099
		loop.mesh = rope
		loop.material_override = cord
		loop.position.y = y
		pouch.add_child(loop)
	for side in [-1,1]:
		var tail := MeshInstance3D.new()
		var strand := CapsuleMesh.new()
		strand.radius = .011
		strand.height = .17
		tail.mesh = strand
		tail.material_override = cord
		tail.position = Vector3(side*.04,.266,.143)
		tail.rotation = Vector3(-.89,0,side*.58)
		pouch.add_child(tail)
	pouch.rotation.y = atan2(start.x-pos.x,start.z-pos.z)
	pouch.position = start
	if start!=pos:
		pouch.create_tween().tween_method(func(t: float):
			pouch.position = start.lerp(pos,t)+Vector3.UP*1.65*t*(1.-t),0.,1.,.42)
	return pouch

func cloth_mesh() -> ArrayMesh:
	# Cross sections give the tied neck deep pleats and a flared, uneven rim.
	var profile := [Vector3(0,0,0),Vector3(.17,.005,.04),Vector3(.24,.075,.045),
		Vector3(.225,.165,.09),Vector3(.158,.247,.14),Vector3(.081,.31,.08),
		Vector3(.081,.33,.08),Vector3(.142,.412,.23),Vector3(.096,.395,.18),Vector3(0,.341,0)]
	var cloth := SurfaceTool.new()
	cloth.begin(Mesh.PRIMITIVE_TRIANGLES)
	const STEPS := 48
	for row in profile.size():
		var ring: Vector3 = profile[row]
		for i in STEPS:
			var angle := TAU*i/STEPS
			var fold := sin(8.*angle+ring.y*3.)+.45*cos(5.*angle)
			var radius := ring.x*(1.+fold*ring.z)
			var y := ring.y+(.023*cos(6.*angle) if row in [7,8] else 0.)
			var shade := .82+.13*fold if row<8 else .48
			cloth.set_color(Color("ad7139")*Color(shade,shade,shade))
			cloth.add_vertex(Vector3(radius*cos(angle),y,radius*sin(angle)*.9))
			if row>0:
				var a := (row-1)*STEPS+i
				var b := (row-1)*STEPS+(i+1)%STEPS
				for index in [a,b,a+STEPS,b,b+STEPS,a+STEPS]:
					cloth.add_index(index)
	cloth.generate_normals()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 1.
	cloth.set_material(material)
	return cloth.commit()
