extends RefCounted

# One record per streamed island. Keep the original render batches and
# rebuild the shared rock collider only when a shell is actually mined.
var land: Node3D
var surface: MeshInstance3D
var arrays: Array
var ranges: Dictionary
var removed := {}
var keys := {}
var trees := []
var rocks := []

func setup(cell: Vector2i,root: Node3D,data,palms: MultiMesh,hardwood: MultiMesh,taken: Dictionary):
	land = root
	var prefix := "%d:%d:"%[cell.x,cell.y]
	for group in [[palms,data.trees],[hardwood,data.canopies]]:
		var batch: MultiMesh = group[0]
		if not batch:
			continue
		for i in batch.instance_count:
			var key := prefix+("palm:" if batch==palms else "tree:")+str(i)
			var frame: Transform3D = group[1][i]
			var entry := {"key":key,"pose":frame,"batch":batch,"index":i,"pos":land.position+frame.origin,"tree":true}
			if taken.has(key):
				hide_tree(entry,false)
			else:
				keys[key] = entry
				trees.append(entry)
	ranges = data.geology.ranges
	if ranges.is_empty():
		return
	surface = land.get_node("RockFaces")
	arrays = data.geology.mesh_arrays()
	for i in ranges:
		var key := prefix+"rock:"+str(i)
		if taken.has(key):
			removed[i] = true
			continue
		var frame: Transform3D = data.stones[i]
		var entry := {"key":key,"index":i,"pos":land.position+frame.origin,"tree":false,"ore":data.geology.ore.has(i),"radius":frame.basis.get_scale().abs().length()*1.65}
		keys[key] = entry
		rocks.append(entry)
	if not removed.is_empty():
		rebuild()

func remove(key: String,animate: bool):
	var entry: Dictionary = keys[key]
	keys.erase(key)
	if entry.tree:
		trees.erase(entry)
		hide_tree(entry,animate)
	else:
		rocks.erase(entry)
		removed[entry.index] = true
		rebuild()

func hide_tree(entry: Dictionary,animate: bool):
	var batch: MultiMesh = entry.batch
	var pose: Transform3D = entry.pose
	batch.set_instance_transform(entry.index,Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO),pose.origin))
	if animate:
		var trunk := MeshInstance3D.new()
		trunk.mesh = batch.mesh
		trunk.transform = pose
		land.add_child(trunk)
		var fall := trunk.create_tween()
		fall.tween_property(trunk,"rotation:x",1.54,.92).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		fall.tween_property(trunk,"scale",Vector3.ONE*.001,.48)
		fall.tween_callback(trunk.queue_free)

func rebuild():
	var live := PackedInt32Array()
	var original: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for i in ranges:
		if not removed.has(i):
			var span: Vector2i = ranges[i]
			live.append_array(original.slice(span.x,span.x+span.y))
	var collider: CollisionShape3D = surface.get_node("RockCollision").get_child(0)
	if live.is_empty():
		surface.mesh = null
		collider.shape = null
		return
	var updated := arrays.duplicate()
	updated[Mesh.ARRAY_INDEX] = live
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,updated)
	surface.mesh = mesh
	collider.shape = mesh.create_trimesh_shape()

func aimed_tree(start: Vector3,end: Vector3) -> Dictionary:
	var best := {}
	var distance := start.distance_to(end)
	for entry in trees:
		var p: Vector3 = entry.pos
		if p.distance_squared_to(start)>49.:
			continue
		var pair := Geometry3D.get_closest_points_between_segments(start,end,p,p+Vector3.UP*4.)
		if pair[0].distance_to(pair[1])<.58 and start.distance_to(pair[0])<=distance:
			best = entry
			distance = start.distance_to(pair[0])
	return best

# Resolve the exact shell even when the physics backend omits face indices.
func struck(hit: Dictionary) -> Dictionary:
	if not surface or hit.collider.get_parent()!=surface:
		return {}
	var p: Vector3 = hit.position-land.position
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var ids: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for entry in rocks:
		if entry.pos.distance_to(hit.position)>entry.radius:
			continue
		var span: Vector2i = ranges[entry.index]
		for j in range(span.x,span.x+span.y,3):
			if Geometry3D.segment_intersects_triangle(p+hit.normal*.01,p-hit.normal*.01,v[ids[j]],v[ids[j+1]],v[ids[j+2]])!=null:
				return entry
	return {}
