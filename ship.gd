extends RigidBody3D

enum { FLOOR, HULL, POST, STAIRS, RAIL, MAST, WHEEL, LOAD, NET, TALL_MAST }
const NAMES := ["Deck","Hull","Post","Stairs","Rail","Mast","Wheel","Cargo","Climbing net","Tall mast"]
const Hull = preload("res://hull.gd")
const STEP := Vector3(Hull.PITCH,Hull.DECK_HEIGHT,Hull.PITCH)
const POST_HEIGHT := Hull.DECK_HEIGHT-.4
const RUN := Hull.DECK_HEIGHT+.26
const SETTLE_DROP := .18
var settling := false
var drop_speed := 0.
var resting_y := 0.
const DIR := [Vector3i.FORWARD,Vector3i.LEFT,Vector3i.BACK,Vector3i.RIGHT]
const WOOD := Color("9e542c")
const LIGHT := Color("c5854a")
const DARK := Color("53291b")
const GOLD := Color("e2ab48")
const BLUE := Color("185164")
const MASS := [480,185,70,165,65,410,100,1500,25,820]
const MASTS := [MAST,TALL_MAST]
const TALL_SCALE := 1.5

static func mast_scale(kind: int) -> float:
	return TALL_SCALE if kind==TALL_MAST else 1.

# Pieces are appended in support order. Undo therefore never orphans a child.
var pieces := []
var decks := {}
var edges := {}
var fittings := {}
var probes := []
var ocean
var sails := 0
const BASE_SPEED := 12.0
const STACK_BONUS := 6.0
const MAX_BRACE := PI/3.
var cruise_speed := 0.
var sail_angle := 0.
var canvas_panels: Array[MeshInstance3D] = []
var throttle := 0.0:
	set(value):
		if throttle==value:
			return
		throttle = clampf(value,0.,1.)
		for panel in canvas_panels:
			trim_canvas(panel)

func trim_canvas(panel: MeshInstance3D):
	panel.scale.y = lerpf(.065,1.,throttle)
	panel.scale.z = lerpf(.23,1.,throttle)
	panel.position.y = panel.get_meta("yard_height")*(1.-panel.scale.y)

var rudder := 0.0
var sealed := false
var form: Hull
var stays: MeshInstance3D
var last_masts := []
var shell: MeshInstance3D
var skin_shapes := []
var hull_depth := .4
var revision := 0

var layers := {}
var forms := {}
var geometry_dirty := false
var nets := {}

# Record the transom in world space so a turn doesn't rotate old foam.
const WAKE_SAMPLES := 16
var transom := Vector3.ZERO
var half_beam := 0.
var wake_lifetime := 0.
var wake_history := PackedVector4Array()
var wake_clock := 0.
var wake_active := false
var water_contact := 0.
var spray := []
var spray_power := 0.
var spray_shape := []

func outline(level := 0) -> Hull:
	if not forms.has(level):
		forms[level] = Hull.new(decks,level,layers.has(level+1))
	return forms[level]

func clearance_at(at: Vector3,loft: Hull) -> float:
	var safe := -INF
	for point_on_skin in loft.ground_points:
		var offset: Vector3 = basis*point_on_skin
		var p := at+offset
		safe = maxf(safe,ocean.bed_height(Vector2(p.x,p.z))-offset.y)
	return safe+.14

func ground_height(at: Vector3,loft: Hull) -> float:
	return maxf(clearance_at(at,loft),loft.depth*.65)

func lift_for_hull():
	var safe := ground_height(position,form) if freeze else clearance_at(position,form)
	if not freeze and safe<=position.y:
		return
	resting_y = safe
	settling = freeze
	drop_speed = 0.
	var pose := global_transform
	pose.origin.y = safe+SETTLE_DROP
	global_transform = pose
	# A frozen kinematic body otherwise queues a sweep from its old pose.
	PhysicsServer3D.body_set_state(get_rid(),PhysicsServer3D.BODY_STATE_TRANSFORM,pose)
	reset_physics_interpolation()

func add_solid(points: Array,level: int,owner_node: Node):
	var shape := CollisionShape3D.new()
	var solid := ConvexPolygonShape3D.new()
	solid.points = PackedVector3Array(points)
	solid.margin = .005
	shape.shape = solid
	shape.position.y = level*STEP.y
	shape.set_meta("level",level)
	if owner_node:
		shape.set_meta("panel",owner_node)
	add_child(shape)
	skin_shapes.append(shape)

func rebuild_shell():
	var previous := hull_depth
	if shell:
		clear_waterline()
		remove_child(shell)
		shell.queue_free()
		shell = null
		stays = null
		last_masts = []
	for node in skin_shapes:
		remove_child(node)
		node.queue_free()
	skin_shapes.clear()
	form = null
	hull_depth = .4
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	shell = MeshInstance3D.new()
	add_child(shell)
	for level in layers:
		var loft := outline(level)
		var skin := MeshInstance3D.new()
		skin.mesh = loft.mesh
		skin.position.y = STEP.y*level
		skin.material_override = mat
		shell.add_child(skin)
		for points in loft.shapes:
			add_solid(points,level,null)
		if level==0:
			form = loft
			hull_depth = loft.depth
			stays = MeshInstance3D.new()
			stays.material_override = mat
			shell.add_child(stays)
			if ocean and ocean.has_method("_get_shader_material"):
				var water: ShaderMaterial = ocean._get_shader_material()
				water.set_shader_parameter("hull_widths",loft.waterline)
				water.set_shader_parameter("hull_limits",Vector2(loft.sections.front().z,loft.sections.back().z))
	for part in pieces:
		if part.kind!=HULL:
			continue
		var level: int = part.cell.y
		var id := key(part.cell,part.side)
		var curved := layers.has(level) and outline(level).panels.has(id)
		var visual: MeshInstance3D = part.nodes[0]
		part.nodes[1].disabled = curved
		if curved:
			var loft := outline(level)
			visual.mesh = loft.panels[id]
			visual.material_override = mat
			visual.transform = Transform3D(Basis.IDENTITY,Vector3.UP*level*STEP.y)
			for points in loft.panel_shapes[id]:
				add_solid(points,level,part.nodes[1])
	if form and previous!=hull_depth and ocean and ocean.has_method("bed_height"):
		lift_for_hull()
	elif not form:
		settling = false
	geometry_dirty = false

func fit_layer(level: int,paid: Dictionary):
	var loft := outline(level)
	for i in range(pieces.size()-1,-1,-1):
		var part: Dictionary = pieces[i]
		if part.kind==HULL and part.cell.y==level:
			remove_piece(i,false)
	layers[level] = true
	forms.erase(level-1)
	for id in loft.panels:
		install(Vector3i(id.x,id.y,id.z),HULL,id.w,false)
		pieces.back().paid = paid.get(id,0)
	geometry_dirty = true
	refresh()

var load_moment := Vector3.ZERO
var weight := 0.0

func _ready():
	freeze_mode = FREEZE_MODE_KINEMATIC
	freeze = true
	can_sleep = false
	max_contacts_reported = 8
	contact_monitor = true
	physics_material_override = PhysicsMaterial.new()
	angular_damp = 3.1
	linear_damp_mode = DAMP_MODE_REPLACE
	linear_damp = 0.
	continuous_cd = true

static func point(cell: Vector3i) -> Vector3:
	return Vector3(cell)*STEP

static func key(cell: Vector3i, side: int) -> Vector4i:
	return Vector4i(cell.x,cell.y,cell.z,side)

func supported(cell: Vector3i) -> bool:
	for d in DIR:
		if decks.has(cell+d):
			return true
	var below := cell+Vector3i.DOWN
	if fittings.get(below)==POST:
		return true
	for part in pieces:
		if part.kind==STAIRS and part.cell+Vector3i.UP+DIR[part.side]==cell:
			return true
	return false

static func mast_clearance(kind: int) -> int:
	return floori((9.*mast_scale(kind)+.4)/STEP.y)

func allows(cell: Vector3i,kind: int,side: int) -> bool:
	if kind==FLOOR:
		if layers.has(cell.y):
			return false
		if cell.y<0 or decks.has(cell) or not supported(cell):
			return false
		for d in 4:
			if edges.has(key(cell+DIR[d],(d+2)%4)):
				return false
		for n in range(1,mast_clearance(TALL_MAST)+1):
			var lower := cell+Vector3i.DOWN*n
			var fitting: int = fittings.get(lower,-1)
			if (fitting in MASTS and n<=mast_clearance(fitting)) or (n==1 and fitting==STAIRS):
				return false
		return true
	if not decks.has(cell):
		return false
	if kind in [HULL,RAIL]:
		if layers.has(cell.y) and (kind!=HULL or not outline(cell.y).panels.has(key(cell,side))):
			return false
		if fittings.get(cell)==STAIRS:
			for part in pieces:
				if part.cell==cell and part.kind==STAIRS and part.side%2==side%2:
					return false
		return not decks.has(cell+DIR[side]) and not edges.has(key(cell,side))
	if fittings.has(cell):
		return false
	if kind in MASTS:
		for n in range(1,mast_clearance(kind)+1):
			if decks.has(cell+Vector3i.UP*n):
				return false
	if kind==STAIRS:
		return not decks.has(cell+Vector3i.UP) and not edges.has(key(cell,side)) and not edges.has(key(cell,(side+2)%4))
	return true

# Geometry and preview share the same local dimensions and pivot.
static func parts(kind: int) -> Array:
	var list := []
	match kind:
		FLOOR:
			for i in 8:
				list.append([Vector3((i-3.5)*.325,-.095,0),Vector3(.322,.19,2.6),LIGHT.darkened(.055*(i%3))])
			for z in [-1.1,0,1.1]:
				list.append([Vector3(0,-.29,z),Vector3(2.59,.2,.24),DARK])
			for x in [-1.12,1.12]:
				for z in [-1.1,1.1]:
					list.append([Vector3(x,0,z),Vector3(.048,.01,.048),DARK])
			for s in [-1,1]:
				list.append([Vector3(s*.085,0,-1.08),Vector3(.045,.012,.27),DARK,false,0.,0.,s*.75])
			list.append([Vector3(0,-.2,0),Vector3(2.6,.4,2.6),null])
		HULL:
			for i in 8:
				var t := i/7.0
				list.append([Vector3(0,-.26+i*.235,-1.185-.085*sin(t*PI)),Vector3(2.6,.24,.16),[DARK,WOOD,LIGHT,WOOD,LIGHT,BLUE,BLUE,GOLD][i]])
			for x in [-1.17,0,1.17]:
				list.append([Vector3(x,.55,-1.1),Vector3(.14,1.8,.13),DARK])
			list.append([Vector3(0,.56,-1.2),Vector3(2.6,1.85,.26),null])
		RAIL:
			for x in [-1.2,-.4,.4,1.2]:
				list.append([Vector3(x,.46,-1.2),Vector3(.11,.92,.11),DARK])
			for y in [.4,.92]:
				list.append([Vector3(0,y,-1.2),Vector3(2.6,.12,.16),LIGHT])
			list.append([Vector3(0,.48,-1.2),Vector3(2.6,.96,.16),null])
		POST:
			list.append([Vector3(0,POST_HEIGHT*.5,0),Vector3(.24,POST_HEIGHT,.24),DARK,true])
			for y in [.12,POST_HEIGHT-.12]:
				list.append([Vector3(0,y,0),Vector3(.39,.24,.39),GOLD])
		STAIRS:
			# Keep the landing on the same grid edge. Extend the foot aft
			# so the walkable ramp stays below the motor's slope limit.
			var steps := ceili(STEP.y/.2)
			var tread := RUN/steps
			for i in steps:
				var z := RUN-STEP.z*.5-(i+.5)*tread
				list.append([Vector3(0,STEP.y*(i+1)/steps-.08,z),Vector3(1.7,.16,tread+.004),LIGHT.darkened(.09*(i%2))])
			var center := Vector3(0,STEP.y*.5-.06,(RUN-STEP.z)*.5)
			list.append([center,Vector3(1.7,.12,Vector2(RUN,STEP.y).length()),null,false,atan2(STEP.y,RUN)])
		MAST, TALL_MAST:
			list.append([Vector3(0,4.5,0),Vector3(.32,9,.32),DARK,true])
			for y in [.3,2.6,8.5]:
				list.append([Vector3(0,y,0),Vector3(.4,.2,.4),GOLD])
			list.append([Vector3(0,8,0),Vector3(7.5,.18,.18),WOOD])
			for i in 16:
				var t := (i+.5)/16.
				list.append([Vector3(0,8-5*t,-.15-.8*sin(t*PI)),Vector3(7-1.2*t,.34,.06),Color("a33326") if i in [0,15] else Color("ffecbf"),false,atan(.8*PI*cos(t*PI)/5)])
			if kind==TALL_MAST:
				for item in list:
					item[0] *= TALL_SCALE
					item[1] *= TALL_SCALE
		WHEEL:
			list.append([Vector3(0,.62,0),Vector3(.32,1.24,.32),WOOD,true])
			for i in 8:
				var a := i*PI/4
				list.append([Vector3(.52*sin(a),1.22+.52*cos(a),.22),Vector3(.45,.09,.1),GOLD,false,0.,-a])
				list.append([Vector3(.35*sin(a),1.22+.35*cos(a),.22),Vector3(.065,.78,.08),DARK,false,0.,-a])
		NET:
			# Local +Z faces outboard. Carry the top of the net back across
			# the cap rail and lash it down the inner face, including preview.
			list.append([Vector3(0,0,0),Vector3(1.48,.076,.08),WOOD])
			for x in [-.66,0.,.66]:
				list.append([Vector3(x,0,-.205),Vector3(.066,.065,.46),DARK])
				list.append([Vector3(x,-.09,-.41),Vector3(.066,.23,.066),DARK])
				list.append([Vector3(x,-.01,0),Vector3(.095,.115,.11),GOLD])
			for i in 7:
				list.append([Vector3((i-3)*.22,-1.5,0),Vector3(.036,3.,.045),DARK])
			for i in 13:
				list.append([Vector3(0,-i*.25,0),Vector3(1.4,.04,.055),LIGHT])
		LOAD:
			list.append([Vector3(0,.55,0),Vector3(1.2,1.1,1.2),WOOD,true])
			for x in [-.48,.48]:
				list.append([Vector3(x,.55,0),Vector3(.11,1.13,1.23),DARK])
	return list

static func model(kind: int,preview := false,cloth := false) -> MeshInstance3D:
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	for item in parts(kind):
		if item[2]==null:
			continue
		if kind in MASTS and not preview and (item[1].z<.1*mast_scale(kind))!=cloth:
			continue
		var box := BoxMesh.new()
		box.size = item[1]
		var data := box.get_mesh_arrays()
		var rot := Basis.from_euler(Vector3(item[4] if item.size()>4 else 0.,item[6] if item.size()>6 else 0.,item[5] if item.size()>5 else 0.))
		mesh.set_color(item[2])
		for idx in data[Mesh.ARRAY_INDEX]:
			mesh.set_normal(rot*data[Mesh.ARRAY_NORMAL][idx])
			mesh.add_vertex(rot*data[Mesh.ARRAY_VERTEX][idx]+item[0])
	var node := MeshInstance3D.new()
	node.mesh = mesh.commit()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = not preview
	if preview:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.material_override = mat
	return node

func install(cell: Vector3i,kind: int,side: int,update := true):
	var visual := model(kind)
	if kind in MASTS:
		var panel := model(kind,false,true)
		panel.set_meta("yard_height",8.*mast_scale(kind))
		visual.add_child(panel)
		canvas_panels.append(panel)
		trim_canvas(panel)
	visual.position = point(cell)
	visual.rotation.y = 0. if kind in MASTS else side*PI/2
	add_child(visual)
	var nodes := [visual]
	for item in parts(kind):
		if item[2]!=null and (item.size()<4 or not item[3]):
			continue
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = item[1]
		shape.shape = box
		shape.transform = visual.transform*Transform3D(Basis(Vector3.RIGHT,item[4] if item.size()>4 else 0.),item[0])
		add_child(shape)
		nodes.append(shape)
	if kind in MASTS:
		visual.rotation.y = sail_angle
	if kind==FLOOR:
		forms.erase(cell.y)
	if kind==HULL and layers.has(cell.y):
		geometry_dirty = true
	pieces.append({"kind":kind,"cell":cell,"side":side,"nodes":nodes,"paid":0})
	if update:
		refresh()

func undo():
	remove_piece(pieces.size()-1)

func remove_piece(index: int,update := true):
	var part: Dictionary = pieces.pop_at(index)
	if part.kind==FLOOR:
		forms.erase(part.cell.y)
	if part.kind==HULL and layers.has(part.cell.y):
		geometry_dirty = true
	if part.kind in MASTS:
		canvas_panels.erase(part.nodes[0].get_child(0))
	for node in part.nodes:
		remove_child(node)
		node.queue_free()
	if update:
		refresh()

func refresh():
	revision += 1
	decks.clear()
	edges.clear()
	fittings.clear()
	nets.clear()
	probes.clear()
	load_moment = Vector3.ZERO
	weight = 0
	sails = 0
	var sail_area := 0.
	var rig_mass := 0.
	for part in pieces:
		var cell: Vector3i = part.cell
		var p := point(cell)
		if part.kind==FLOOR:
			decks[cell] = true
			p.y -= .2
		elif part.kind==NET:
			nets[key(cell,part.side)] = part
		elif part.kind in [HULL,RAIL]:
			edges[key(cell,part.side)] = part.kind
			p += Vector3(DIR[part.side])*1.2+Vector3.UP*.5
		else:
			fittings[cell] = part.kind
			p.y += 4.*mast_scale(part.kind) if part.kind in MASTS else .65
			if part.kind in MASTS:
				sails += 1
				sail_area += pow(mast_scale(part.kind),2.)
				rig_mass += MASS[part.kind]
		weight += MASS[part.kind]
		load_moment += p*MASS[part.kind]
	sealed = true
	for cell in decks:
		if cell.y!=0:
			continue
		for side in 4:
			if not decks.has(cell+DIR[side]) and edges.get(key(cell,side))!=HULL:
				sealed = false
		for x in [-.72,.72]:
			for z in [-.72,.72]:
				probes.append(point(cell)+Vector3(x,-.4,z))
	if geometry_dirty:
		for level in layers.keys():
			if not pieces.any(func(part): return part.kind==HULL and part.cell.y==level):
				layers.erase(level)
				forms.erase(level-1)
		rebuild_shell()
	if form:
		var masts := []
		for panel in canvas_panels:
			masts.append({"foot":panel.get_parent().position,"scale":panel.get_meta("yard_height")/8.})
		if masts!=last_masts:
			last_masts = masts.duplicate()
			var top_level: int = layers.keys().max()
			stays.mesh = null if masts.is_empty() else outline(top_level).standing_rigging(masts,form.bowsprit_tip)
		probes.clear()
		for sample in form.samples:
			probes.append(sample[0])
		# Structural timber and ballast scale with enclosed volume.
		var ballast := form.volume*228.
		load_moment += form.centroid*Vector3(1,.65,1)*ballast
		weight += ballast
	mass = weight
	measure_waterline()
	# A mast always adds speed. Its weight still affects draft and balance.
	var hull_tonnes := (weight-rig_mass)/1000.
	var size_factor := .7+.4/(1.+hull_tonnes/12.)
	cruise_speed = (BASE_SPEED+STACK_BONUS*log(sail_area))*size_factor if sails>0 else 0.
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = load_moment/weight

func measure_waterline() -> void:
	var bounds := Rect2()
	if form:
		for station in form.sections:
			var port := Vector2(station.mid-station.half,station.z)
			var starboard := Vector2(station.mid+station.half,station.z)
			if bounds.size==Vector2.ZERO:
				bounds.position = port
			bounds = bounds.expand(port).expand(starboard)
		var aft: Dictionary = form.sections.back()
		transom = Vector3(aft.mid,0,aft.z)
		half_beam = aft.half
	else:
		var stern := Rect2()
		var bow := Rect2()
		for cell in decks:
			if cell.y!=0:
				continue
			var tile := Rect2(Vector2(cell.x,cell.z)*STEP.x-Vector2.ONE*STEP.x*.5,Vector2.ONE*STEP.x)
			if not bow.has_area() or tile.position.y<bow.position.y:
				bow = tile
			elif tile.position.y==bow.position.y:
				bow = bow.merge(tile)
			bounds = bounds.merge(tile) if bounds.has_area() else tile
			if not stern.has_area() or tile.end.y>stern.end.y:
				stern = tile
			elif tile.end.y==stern.end.y:
				stern = stern.merge(tile)
		transom = Vector3(stern.get_center().x,0,bounds.end.y)
		half_beam = stern.size.x*.5
		prepare_spray(bow)
	if form:
		prepare_spray(bounds)
	wake_lifetime = clampf(2.6+bounds.size.y*.095+bounds.size.x*.075,3.,8.)

func prepare_spray(bow: Rect2):
	if spray_shape==[bow,form]:
		return
	spray_shape = [bow,form]
	for jet in spray:
		jet.queue_free()
	spray.clear()
	if not bow.has_area():
		return
	var foam := GradientTexture2D.new()
	foam.fill = GradientTexture2D.FILL_RADIAL
	foam.fill_from = Vector2(.5,.5)
	foam.fill_to = Vector2(1.,.5)
	foam.gradient = Gradient.new()
	foam.gradient.colors = PackedColorArray([Color("edffffed"),Color("abedff00")])
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = foam
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.vertex_color_use_as_albedo = true
	mat.billboard_keep_scale = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var drop := QuadMesh.new()
	drop.material = mat
	for side in [-1,1]:
		for i in 6:
			var t := i/5.
			var point_local := Vector3(bow.get_center().x+side*bow.size.x*.5*t,0,bow.position.y-.08)
			if form:
				var section: Dictionary = form.sections[roundi(t*minf(form.sections.size()*.36,13.))]
				point_local = Vector3(section.mid+side*(section.half+.08),0,section.z)
			var jet := CPUParticles3D.new()
			jet.emitting = false
			jet.mesh = drop
			jet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			jet.amount = 75
			jet.lifetime = .79
			jet.randomness = .48
			jet.spread = 26.
			jet.gravity = Vector3.DOWN*12.
			jet.local_coords = false
			jet.color_ramp = Gradient.new()
			jet.color_ramp.colors = PackedColorArray([Color.WHITE,Color(1,1,1,0)])
			jet.set_meta("origin",point_local)
			jet.set_meta("fan",Vector3(side*(2.9-t),5.55-1.7*t,-.65))
			add_child(jet)
			spray.append(jet)

func update_spray(speed: float):
	spray_power = smoothstep(2.8,4.6,speed)*smoothstep(0.,.35,water_contact) if not freeze else 0.
	var growth := spray_power*(1.+.32*smoothstep(4.6,16.,speed))
	for jet in spray:
		jet.emitting = growth>.01
		if not jet.emitting:
			continue
		var p := to_global(jet.get_meta("origin"))
		p.y = ocean.get_wave_height(Vector2(p.x,p.z))+.06
		jet.global_position = p
		var launch: Vector3 = global_basis*jet.get_meta("fan")*growth+linear_velocity*.47
		jet.direction = launch.normalized()
		jet.initial_velocity_min = launch.length()*.52
		jet.initial_velocity_max = launch.length()
		jet.scale_amount_min = .055*growth
		jet.scale_amount_max = .34*growth

func update_wake(dt: float) -> void:
	if not ocean or not ocean.has_method("_get_shader_material"):
		return
	var speed := maxf(0.,-linear_velocity.dot(global_basis.z))
	update_spray(speed)
	var power := smoothstep(.4,6.,speed)*smoothstep(0.,.35,water_contact) if not freeze else 0.
	if power==0. and not wake_active:
		return
	var mat: ShaderMaterial = ocean._get_shader_material()
	var p := to_global(transom)
	var head := Vector4(p.x,p.z,half_beam,power)
	var interval := wake_lifetime/(WAKE_SAMPLES-1)
	var last := wake_history[0] if not wake_history.is_empty() else head
	if not wake_active or Vector2(last.x-p.x,last.y-p.z).length()>maxf(12.,speed*(interval+dt)*2.):
		wake_history.resize(WAKE_SAMPLES-1)
		wake_history.fill(head)
		wake_clock = 0.
	wake_clock+=dt
	if wake_clock>=interval:
		wake_clock = fmod(wake_clock,interval)
		wake_history.insert(0,head)
		wake_history.resize(WAKE_SAMPLES-1)
	var trail := PackedVector4Array([head])
	var bounds := Rect2(Vector2(p.x,p.z),Vector2.ZERO)
	var spread := half_beam
	var previous := head
	var length := 0.
	wake_active = power>0.
	for sample in wake_history:
		length+=Vector2(sample.x-previous.x,sample.y-previous.y).length()
		var width := sample.z+length*.21
		spread = maxf(spread,width)
		var age := (trail.size()-1+wake_clock/interval)/(WAKE_SAMPLES-1.)
		var intensity := sample.w*(1.-smoothstep(.05,1.,age))
		wake_active = wake_active or intensity>.001
		trail.append(Vector4(sample.x,sample.y,width,intensity))
		bounds = bounds.expand(Vector2(sample.x,sample.y))
		previous = sample
	if not wake_active:
		mat.set_shader_parameter("wake_bounds",Vector4.ZERO)
		return
	bounds = bounds.grow(spread*1.5+2.)
	mat.set_shader_parameter("wake_bounds",Vector4(bounds.position.x,bounds.position.y,bounds.end.x,bounds.end.y))
	mat.set_shader_parameter("stern_trail",trail)

func _exit_tree():
	if is_instance_valid(ocean) and ocean is Node and ocean.is_inside_tree():
		clear_waterline()
		if wake_active:
			ocean._get_shader_material().set_shader_parameter("wake_bounds",Vector4.ZERO)

func clear_waterline():
	if ocean and ocean.has_method("_get_shader_material"):
		var mat: ShaderMaterial = ocean._get_shader_material()
		if mat:
			mat.set_shader_parameter("hull_limits",Vector2.ZERO)

func _process(dt: float):
	update_wake(dt)
	if form and ocean.has_method("_get_shader_material"):
		var mat: ShaderMaterial = ocean._get_shader_material()
		mat.set_shader_parameter("world_to_hull",global_transform.affine_inverse())

	if sails==0:
		return
	# Turn the yard and cloth together. Project wind onto the beam so
	# crossing a headwind sweeps through center instead of flipping sides.
	var wind: Vector2 = ocean.wind_direction.normalized()
	var beam := Vector2(global_basis.x.x,global_basis.x.z).normalized()
	var target := -asin(clampf(wind.dot(beam),-1.,1.))
	target = clampf(target,-MAX_BRACE,MAX_BRACE)*smoothstep(0.,.2,throttle)
	sail_angle = lerpf(sail_angle,target,1.-exp(-3.*dt))
	for panel in canvas_panels:
		panel.get_parent().rotation.y = sail_angle

func _physics_process(_dt):
	if freeze and settling:
		drop_speed += 9.81*_dt
		position.y = maxf(resting_y,position.y-drop_speed*_dt)
		settling = position.y>resting_y+.0001
	if freeze:
		return
	var wet := 0
	for i in probes.size():
		var probe: Vector3 = probes[i]
		var offset: Vector3 = basis*probe
		var p := position+offset
		var depth: float = ocean.get_wave_height(Vector2(p.x,p.z))-p.y
		if depth<=0:
			continue
		wet += 1
		var speed := (linear_velocity+angular_velocity.cross(offset-basis*center_of_mass)).y
		var lift := clampf(depth-.12*speed,0,.4)*1.69
		if form:
			# Integral of a half ellipse, measured from keel to deck.
			var d: float = form.samples[i][2]
			var h := clampf(depth-.24*speed,0,d+.9)
			var u := clampf(1.-h/d,0,1)
			lift = form.samples[i][1]*(.5*d*(acos(u)-u*sqrt(1.-u*u))+maxf(h-d,0))
		apply_force(Vector3.UP*10055*lift,offset)
	# Drive in the horizontal plane so pitching into waves cannot launch the ship.
	var forward := Vector3(-basis.z.x,0,-basis.z.z).normalized()
	var right := forward.cross(Vector3.UP)
	var error := throttle*cruise_speed-linear_velocity.dot(forward)
	var acceleration := error*(.64 if error>0. else .38)
	var water := float(wet)/probes.size()
	water_contact = water
	apply_central_force((forward*acceleration-right*linear_velocity.dot(right)*2.)*mass*water)
	apply_torque(Vector3.UP*rudder*mass*water*minf(absf(linear_velocity.dot(forward))+.3,2)*sqrt(probes.size()))

func removal_block(index: int) -> String:
	var target: Dictionary = pieces[index]
	if target.kind==HULL and nets.has(key(target.cell,target.side)):
		return "Remove the climbing net first"
	if target.kind==FLOOR and layers.has(target.cell.y):
		return "Remove the rounded sides on this deck first"
	if target.kind not in [FLOOR,STAIRS,POST]:
		return ""
	var remaining := decks.duplicate()
	if target.kind==FLOOR:
		for part in pieces:
			if part.cell==target.cell and part.kind!=FLOOR:
				return "Remove attached parts first"
		remaining.erase(target.cell)
		if remaining.is_empty():
			return ""
	var links := {}
	var stack := []
	for c in remaining:
		links[c] = []
		if c.y==0 and stack.is_empty():
			stack.append(c)
	for i in pieces.size():
		var part: Dictionary = pieces[i]
		if i==index or part.kind not in [POST,STAIRS]:
			continue
		var top: Vector3i = part.cell+Vector3i.UP
		if part.kind==STAIRS:
			top += DIR[part.side]
		if remaining.has(top):
			links[part.cell].append(top)
			links[top].append(part.cell)
	while not stack.is_empty():
		var c: Vector3i = stack.pop_back()
		if not remaining.erase(c):
			continue
		stack.append_array(links[c])
		for d in DIR:
			if remaining.has(c+d):
				stack.append(c+d)
	return "" if remaining.is_empty() else "This piece holds the ship together"

func mount_for(part: Dictionary,hit: Vector3) -> Array:
	var normal := Vector3(DIR[part.side])
	var anchor := point(part.cell)+normal*1.36+Vector3.UP*1.53
	if layers.has(part.cell.y):
		var id := key(part.cell,part.side)
		var best := INF
		for segment in outline(part.cell.y).panel_shapes[id]:
			var p: Vector3 = (segment[2]+segment[3])*.5+Vector3.UP*part.cell.y*STEP.y
			var dist := p.distance_squared_to(hit)
			if dist<best:
				best = dist
				var tangent: Vector3 = (segment[1]-segment[0]).normalized()
				var dir := tangent.cross(Vector3.UP).normalized()
				normal = dir if dir.dot(Vector3(DIR[part.side]))>=0 else -dir
				anchor = p+normal*.22+Vector3.UP*.03
	return [anchor,normal]

func net_pose(anchor: Vector3,normal: Vector3,drop: float) -> Transform3D:
	var axes := Basis(Vector3.UP,atan2(normal.x,normal.z))
	return Transform3D(axes.scaled_local(Vector3(1,drop/3.,1)),anchor)

func install_net(cell: Vector3i,side: int,anchor: Vector3,normal: Vector3,drop: float,paid: int):
	var visual := model(NET)
	visual.transform = net_pose(anchor,normal,drop)
	add_child(visual)
	var area := Area3D.new()
	area.collision_layer = 4
	area.collision_mask = 0
	area.monitoring = false
	area.monitorable = false
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.38,drop,.12)
	shape.shape = box
	area.add_child(shape)
	area.transform = Transform3D(visual.basis.orthonormalized(),anchor-Vector3.UP*drop*.5)
	add_child(area)
	pieces.append({"kind":NET,"cell":cell,"side":side,"nodes":[visual,area],"paid":paid,"anchor":anchor,"normal":normal,"drop":drop})
	refresh()
