extends Node3D

const Island := preload("res://island.gd")
const Layout := preload("res://archipelago.gd")
const SPACING := Layout.SPACING
@export var charge_ship_materials := false
@export var world_seed := 1337
var active := {}
var jobs := {}
var seabed := MeshInstance3D.new()
var terrain := ShaderMaterial.new()
var palm: ArrayMesh
var rock := ShaderMaterial.new()
var shrub: ArrayMesh
var grass: ArrayMesh
var canopy: ArrayMesh
var spawned := false
var focus := Vector2i(99999,99999)
var crew := preload("res://crew.gd").new()
var yard := preload("res://shipyard.gd").new()
var landing := Vector3.ZERO
var landing_yaw := 0.
var extra_cells := {}
var epoch := 0
var retired: Array[int] = []
var banner := Label.new()
var banner_time := 0.
var pending: Array[Vector2i] = []

func _ready() -> void:
	terrain.shader = preload("res://terrain.gdshader")
	terrain.set_shader_parameter("grass",preload("res://textures/grass_ground.png"))
	terrain.set_shader_parameter("sand",preload("res://textures/coast_sand_01.png"))
	terrain.set_shader_parameter("rock",preload("res://textures/rock_face.png"))
	terrain.set_shader_parameter("grass_surface",preload("res://textures/grass_ground_surface.png"))
	terrain.set_shader_parameter("sand_surface",preload("res://textures/coast_sand_01_surface.png"))
	terrain.set_shader_parameter("rock_surface",preload("res://textures/rock_face_surface.png"))
	# The island slopes sink slightly into this plane to avoid coplanar faces.
	var plane := PlaneMesh.new()
	plane.size = Vector2.ONE*10000.
	plane.subdivide_width = 63
	plane.subdivide_depth = 63
	seabed.mesh = plane
	seabed.material_override = terrain
	seabed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(seabed)
	# Infinite collision also covers distant crew and empty cells.
	var floor_body := StaticBody3D.new()
	var floor_shape := CollisionShape3D.new()
	floor_shape.shape = WorldBoundaryShape3D.new()
	floor_body.position.y = Island.FLOOR_Y
	floor_body.add_child(floor_shape)
	add_child(floor_body)
	rock.shader = preload("res://scatter.gdshader")
	rock.set_shader_parameter("stone_map",preload("res://textures/rock_face.png"))
	rock.set_shader_parameter("surface_map",preload("res://textures/rock_face_surface.png"))
	palm = preload("res://palm.gd").new().create("palm")
	shrub = preload("res://palm.gd").new().create("understory")
	grass = preload("res://palm.gd").new().create("grass")
	canopy = preload("res://palm.gd").new().create("canopy")
	banner.position = Vector2(24,22)
	banner.add_theme_font_size_override("font_size",22)
	banner.add_theme_constant_override("outline_size",6)
	banner.add_theme_color_override("font_outline_color",Color("102838"))
	add_child(banner)
	$Player.ocean = $Ocean
	crew.name="Crew"
	add_child(crew)
	add_child(yard)
	start_seed(world_seed)

func start_seed(number: int) -> void:
	crew.loot.reset()
	yard.reset()
	epoch+=1
	world_seed=number
	spawned=false
	banner.text = "Generating islands   /   Seed %d" % world_seed
	banner.show()
	for job in jobs.values():
		retired.append(job.id)
	jobs.clear()
	for land in active.values():
		remove_child(land)
		land.queue_free()
	active.clear()
	$Player.set_flying(false)
	$Ocean.clear_coasts()
	$Player.set_input_enabled(false)
	$Player.position = Vector3(0,40,150)
	refresh(Vector2i.ZERO)

func refresh(cell: Vector2i) -> void:
	focus = cell
	seabed.position = Vector3(cell.x*SPACING,Island.FLOOR_Y,cell.y*SPACING)
	$Ocean.set_coast(active.get(cell))
	for c in active.keys():
		if Vector2i(c).distance_squared_to(cell)>8 and not extra_cells.has(c):
			crew.loot.unload_cell(c)
			$Ocean.unregister_coast(c)
			active[c].queue_free()
			active.erase(c)
	pending.clear()
	for x in range(-2,3):
		for y in range(-2,3):
			var c := cell + Vector2i(x,y)
			if c.distance_squared_to(cell)<=5 and not active.has(c) and not jobs.has(c) and Layout.occupied(c,world_seed):
				pending.append(c)
	for c in extra_cells:
		if not active.has(c) and not jobs.has(c) and not pending.has(c) and Layout.occupied(c,world_seed):
			pending.append(c)
	pending.sort_custom(func(a,b): return a.distance_squared_to(cell)<b.distance_squared_to(cell))

func _process(dt: float) -> void:
	if spawned and banner.visible:
		banner_time-=dt
		banner.visible=banner_time>0.
	for id in retired.duplicate():
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			retired.erase(id)
	var pos: Vector3 = $Player.position
	var cell := Vector2i((Vector2(pos.x,pos.z)/SPACING).round())
	# Each guest streams their own visible world. The host also keeps physics
	# loaded at remote cells and the landing site for late arrivals.
	var needed := {}
	if crew.role==crew.HOST:
		needed[Vector2i.ZERO]=true
		for pawn in crew.remotes.values():
			var point: Vector3=pawn.position
			needed[Vector2i((Vector2(point.x,point.z)/SPACING).round())]=true
	if cell!=focus or needed!=extra_cells:
		extra_cells=needed
		refresh(cell)
	$Ocean.position = Vector3(pos.x,0,pos.z).snapped(Vector3.ONE*2)
	for c in jobs.keys():
		var id: int = jobs[c].id
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
			if Vector2i(c).distance_squared_to(focus)<=8 or extra_cells.has(c):
				install(c,jobs[c].data)
			jobs.erase(c)
			break
	while jobs.size()+retired.size()<2 and not pending.is_empty():
		var c: Vector2i = pending.pop_front()
		var data := Island.new()
		var key := hash(Vector3i(c.x,world_seed,c.y))
		var id := WorkerThreadPool.add_task(data.generate.bind(key,c==Vector2i.ZERO))
		jobs[c] = {"id":id,"data":data}

func install(c: Vector2i, data: Island) -> void:
	var land := MeshInstance3D.new()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,data.arrays,[],data.lods)
	land.mesh = mesh
	land.material_override = terrain
	land.position = Layout.center(c,data.offset)
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var shape := HeightMapShape3D.new()
	shape.map_width = Island.N
	shape.map_depth = Island.N
	shape.map_data = data.heights
	col.shape = shape
	body.scale = Vector3(Island.STEP,1,Island.STEP)
	body.add_child(col)
	land.add_child(body)
	var palms := add_batch(land,palm,data.trees)
	if not data.geology.fixed_indices.is_empty():
		add_geology(land,data.geology.mesh_arrays())
	add_batch(land,shrub,data.bushes)
	var hardwood := add_batch(land,canopy,data.canopies)
	add_batch(land,grass,data.tufts)
	add_child(land)
	active[c] = land
	crew.loot.populate(c,land,data,palms,hardwood)
	$Ocean.register_coast(c,land.position,data.heights)
	if c==focus:
		$Ocean.set_coast(land)
	if c == Vector2i.ZERO and not spawned:
		land_player(body,data.spawn,epoch)

func land_player(body: StaticBody3D, target: Vector3, generation: int) -> void:
	# Wait for the new physics shape. Ignore callbacks from superseded seeds.
	while generation==epoch:
		await get_tree().physics_frame
		if generation!=epoch:
			return
		var query := PhysicsRayQueryParameters3D.create(target+Vector3.UP*4.,target-Vector3.UP*3.)
		query.exclude = [$Player.get_rid()]
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if hit.get("collider")!=body or hit.position.y<1.8 or hit.normal.y<.78:
			continue
		landing=hit.position+Vector3.UP*.1
		landing_yaw=atan2(target.x,target.z)+.96
		$Player.teleport_to(landing)
		$Player.face_heading(landing_yaw)
		$Player.set_spawn_here()
		spawned = true
		crew.landed()
		banner.text="Seed %d     N  Next     Shift + N  Previous" % world_seed
		if crew.role==crew.CLIENT:
			banner.text="Crew world   /   Seed %d" % world_seed
		banner.visible = crew.role==crew.CLIENT
		banner_time=3.
		return

# One shared surface for fixed outcrops, plus removable small shells.
func add_geology(land: Node3D, arrays: Array) -> MeshInstance3D:
	var surface := MeshInstance3D.new()
	surface.name = "RockFaces"
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	surface.mesh = mesh
	surface.material_override = rock
	var body := StaticBody3D.new()
	body.name = "RockCollision"
	var collider := CollisionShape3D.new()
	collider.shape = mesh.create_trimesh_shape()
	body.add_child(collider)
	surface.add_child(body)
	land.add_child(surface)
	return surface

func add_batch(land: Node3D, model: Mesh, transforms: Array[Transform3D]) -> MultiMesh:
	if transforms.is_empty():
		return null
	var grove := MultiMeshInstance3D.new()
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = model
	batch.instance_count = transforms.size()
	for i in transforms.size():
		batch.set_instance_transform(i,transforms[i])
	grove.multimesh = batch
	grove.visibility_range_end = 360 if model==shrub else 690
	grove.visibility_range_end_margin = 70
	if model==grass:
		grove.visibility_range_end = 300
		grove.visibility_range_end_margin = 42
		grove.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grove.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	land.add_child(grove)
	return batch

func _unhandled_input(event: InputEvent) -> void:
	if crew.inventory.visible or crew.panel.visible or crew.role==crew.CONNECTING or (crew.role==crew.CLIENT and not crew.admitted):
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_F6,KEY_N]:
		crew.change_seed(world_seed+(-1 if event.shift_pressed else 1))
		get_viewport().set_input_as_handled()
	elif spawned and event.is_action_pressed("ui_cancel"):
		$Player.set_input_enabled(Input.mouse_mode!=Input.MOUSE_MODE_CAPTURED)

func _exit_tree() -> void:
	for id in retired:
		WorkerThreadPool.wait_for_task_completion(id)
	for job in jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.id)
