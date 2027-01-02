extends Node3D
# One registry per streamed island. No physics bodies or scripts per plant.
const Library = preload("res://art/island/windward.glb")
const Island = preload("res://island.gd")
static var models := {}
static var stone := ShaderMaterial.new()

static func model(key: String) -> Mesh:
	if models.is_empty():
		stone.shader = preload("res://scatter.gdshader")
		stone.set_shader_parameter("stone_map",preload("res://art/island/limestone.png"))
		stone.set_shader_parameter("surface_map",preload("res://art/island/limestone_surface.png"))
		var plant := ShaderMaterial.new()
		plant.shader = preload("res://leaves.gdshader")
		plant.set_shader_parameter("bark",preload("res://textures/bark_willow.png"))
		plant.set_shader_parameter("bark_detail",preload("res://textures/bark_willow_surface.png"))
		plant.set_shader_parameter("leaf",preload("res://art/island/foliage.png"))
		plant.set_shader_parameter("leaf_detail",preload("res://textures/forest_leaves_03_surface.png"))
		var source := Library.instantiate()
		for part in source.find_children("*","MeshInstance3D",true,false):
			part.mesh.surface_set_material(0,stone if part.name==&"Pebble" else plant)
			models[String(part.name)] = part.mesh
		source.free()
	return models[key]

class Target:
	var kind: String
	var frame: Transform3D # Island-local hinge for trees, origin otherwise
	var standing: Transform3D
	var top: Mesh
	var stump: MeshInstance3D
	var variant: String
	var batch: MultiMesh
	var slot: int
	var harvested := false

var targets := {}
var prefix: String
var rocks: MeshInstance3D
var collider: CollisionShape3D
var rock_ids: Array[String] = []
var starts: PackedInt32Array
var original_indices: PackedInt32Array
var visible_faces := PackedInt32Array()
var visible_ids: Array[String] = []

func populate(world_seed: int, cell: Vector2i, data: Island) -> void:
	model("Pebble") # Initialize shared materials even on bare reefs.
	prefix = "%d/%d/%d/" % [world_seed,cell.x,cell.y]
	scatter("Palm",data.trees,["Palm0","Palm1","Palm2"],.84)
	scatter("Grape",data.canopies,["Grape0","Grape1"],1.12)
	scatter("Shrub",data.bushes,["Fern","Plantain","Thicket"])
	batch("Dune",data.tufts,300)
	if data.stones.is_empty():
		return
	for i in data.stones.size():
		var frame := data.stones[i]
		if frame.basis.get_scale().y>1.:
			rock_ids.append("") # Permanent cliff
		else:
			var id := prefix+"Rock/"+str(i)
			rock_ids.append(id)
			var target := Target.new()
			target.kind = "Rock"
			target.frame = frame
			targets[id] = target
	starts = data.geology.face_starts
	original_indices = data.geology.indices
	visible_faces = starts.duplicate()
	visible_ids = rock_ids.duplicate()
	rocks = MeshInstance3D.new()
	rocks.name = "RockFaces"
	rocks.material_override = stone
	var body := StaticBody3D.new()
	body.name = "RockCollision"
	collider = CollisionShape3D.new()
	install_rocks(data.geology.mesh_arrays())
	body.add_child(collider)
	rocks.add_child(body)
	get_parent().add_child(rocks)

func scatter(kind: String, placements: Array[Transform3D], variants: Array, cut := 0.) -> void:
	var groups := {}
	for i in placements.size():
		var id := prefix+kind+"/"+str(i)
		var key: String = variants[hash(id)%variants.size()]
		if not groups.has(key):
			groups[key] = []
		groups[key].append(id)
		var target := Target.new()
		target.kind = kind
		target.frame = placements[i]
		targets[id] = target
	for key in groups:
		var transforms: Array[Transform3D] = []
		for id in groups[key]:
			var target: Target = targets[id]
			target.slot = transforms.size()
			transforms.append(target.frame)
		var instances := batch(key+("Whole" if cut>0. else ""),transforms,690 if cut>0. else 360)
		for id in groups[key]:
			var target: Target = targets[id]
			target.batch = instances
			target.variant = key
			target.standing = target.frame
			if cut>0.:
				target.top = model(key+"Top")
				target.frame = target.standing.translated_local(Vector3.UP*cut)

func batch(key: String, frames: Array[Transform3D], distance: int) -> MultiMesh:
	if frames.is_empty():
		return null
	var grove := MultiMeshInstance3D.new()
	grove.name = key
	var instances := MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.mesh = model(key)
	instances.instance_count = frames.size()
	for i in frames.size():
		instances.set_instance_transform(i,frames[i])
	grove.multimesh = instances
	grove.extra_cull_margin = .25
	grove.visibility_range_end = distance
	grove.visibility_range_end_margin = 42 if key=="Dune" else 70
	if key=="Dune":
		grove.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grove.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	add_child(grove)
	return instances

func rock_at_face(face: int) -> String:
	if not rocks or not rocks.visible or face<0 or face>=rocks.mesh.surface_get_array_index_len(0)/3:
		return ""
	return visible_ids[visible_faces.bsearch(face,false)-1]

func set_harvested(id: String, value: bool) -> void:
	var target: Target = targets.get(id)
	if not target or target.harvested==value:
		return
	target.harvested = value
	if target.batch:
		var frame := target.standing
		if target.top:
			if value:
				target.stump = MeshInstance3D.new()
				target.stump.mesh = model(target.variant+"Stump")
				target.stump.transform = frame
				target.stump.visibility_range_end = 360
				add_child(target.stump)
			else:
				target.stump.queue_free()
				target.stump = null
		if value:
			frame.basis = Basis.IDENTITY.scaled(Vector3.ZERO)
		target.batch.set_instance_transform(target.slot,frame)
		return
	# Rebuild from original face spans so ray hits still identify the correct stone.
	var arrays := rocks.mesh.surface_get_arrays(0)
	var indices := PackedInt32Array()
	visible_faces.clear()
	visible_ids.clear()
	for i in rock_ids.size():
		var key := rock_ids[i]
		if key!="" and targets[key].harvested:
			continue
		visible_ids.append(key)
		visible_faces.append(indices.size()/3)
		var end := starts[i+1]*3 if i+1<starts.size() else original_indices.size()
		indices.append_array(original_indices.slice(starts[i]*3,end))
	arrays[Mesh.ARRAY_INDEX] = indices
	install_rocks(arrays)

func install_rocks(arrays: Array) -> void:
	rocks.visible = not arrays[Mesh.ARRAY_INDEX].is_empty()
	if rocks.visible:
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		rocks.mesh = mesh
		collider.shape = mesh.create_trimesh_shape()
	else:
		collider.shape = null
