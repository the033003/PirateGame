extends SceneTree

const Resources = preload("res://island_resources.gd")
const Island = preload("res://island.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var data := Island.new()
	data.generate(hash(Vector3i(0,1337,0)),true)
	var land := Node3D.new()
	root.add_child(land)
	var registry := Resources.new()
	land.add_child(registry)
	registry.populate(1337,Vector2i.ZERO,data)
	await process_frame
	for kind in ["Palm","Grape","Shrub"]:
		var id := registry.prefix+str(kind)+"/0"
		var target: Resources.Target = registry.targets[id]
		var batch := target.batch
		var other := batch.get_instance_transform(1)
		registry.set_harvested(id,true)
		if kind!="Shrub":
			assert(batch.mesh==Resources.model(target.variant+"Whole"))
			assert(target.top==Resources.model(target.variant+"Top"))
			var cut := .84 if kind=="Palm" else 1.12
			assert(target.stump.transform.translated_local(Vector3.UP*cut).is_equal_approx(target.frame))
		assert(batch.get_instance_transform(0).basis.determinant()==0.)
		assert(batch.get_instance_transform(1).is_equal_approx(other))
		registry.set_harvested(id,false)
		assert(batch.get_instance_transform(0).is_equal_approx(target.standing))
		assert(target.stump==null)
	var before: int = registry.collider.shape.get_faces().size()
	var index := 0
	while registry.rock_ids[index]=="":
		index+=1
	var face := registry.starts[index]
	var stone := registry.rock_at_face(face)
	assert(stone==registry.rock_ids[index])
	registry.set_harvested(stone,true)
	assert(registry.rock_at_face(face)!=stone)
	assert(registry.collider.shape.get_faces().size()<before)
	assert(registry.collider.shape.get_faces().size()==registry.rocks.mesh.surface_get_array_index_len(0))
	registry.set_harvested(stone,false)
	assert(registry.rock_at_face(face)==stone)
	assert(registry.collider.shape.get_faces().size()==before)
	print("Island art tests passed. Targets ",registry.targets.size())
	land.queue_free()
	quit()
