extends RigidBody3D

enum { FLOOR, HULL, POST, STAIRS, RAIL, MAST, WHEEL, LOAD, NET }
const NAMES := ["Deck","Hull","Post","Stairs","Rail","Mast","Wheel","Cargo","Climbing net"]
const Hull = preload("res://hull.gd")
const STEP := Vector3(Hull.PITCH,Hull.DECK_HEIGHT,Hull.PITCH)
const POST_HEIGHT := Hull.DECK_HEIGHT-.4
const RUN := Hull.DECK_HEIGHT+.26
const SETTLE_DROP := .18
var settling := false
var drop_speed := 0.
var resting_y := 0.
const DIR := [Vector3i.FORWARD,Vector3i.LEFT,Vector3i.BACK,Vector3i.RIGHT]
const LIGHT := Color("c5854a")
const DARK := Color("53291b")
const BLUE := Color("185164")
const MASS := [480,185,70,165,65,410,100,1500,25]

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
var brace_limits := {}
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
	panel.position.y = 8.*(1.-panel.scale.y)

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

func outline(level := 0) -> Hull:
	if not forms.has(level):
		var landings := []
		for part in pieces:
			if part.kind==STAIRS and part.cell.y+1==level and part.side%2==0:
				landings.append(point(part.cell)+Vector3(DIR[part.side])*STEP.z*.5)
		var support := outline(level-1) if layers.has(level-1) else null
		forms[level] = Hull.new(decks,level,layers.has(level+1),landings,support)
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
		brace_limits = {}
	for node in skin_shapes:
		remove_child(node)
		node.queue_free()
	skin_shapes.clear()
	form = null
	hull_depth = .4
	var mat := finish()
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

func allows(cell: Vector3i,kind: int,side: int) -> bool:
	if kind==FLOOR:
		if layers.has(cell.y):
			return false
		if cell.y<0 or decks.has(cell) or not supported(cell):
			return false
		for d in 4:
			if edges.has(key(cell+DIR[d],(d+2)%4)):
				return false
		for n in range(1,5):
			var lower := cell+Vector3i.DOWN*n
			if fittings.get(lower)==MAST or (n==1 and fittings.get(lower)==STAIRS):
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
	if kind==MAST:
		for n in range(1,5):
			if decks.has(cell+Vector3i.UP*n):
				return false
	if kind==STAIRS:
		return not decks.has(cell+Vector3i.UP) and not edges.has(key(cell,side)) and not edges.has(key(cell,(side+2)%4))
	return true

# Geometry and preview share the same local dimensions and pivot.
# The silhouettes are authored in Blender, while these simple volumes also
# serve as occupancy probes for building and movement.
static func parts(kind: int) -> Array:
	match kind:
		FLOOR: return [[Vector3(0,-.2,0),Vector3(2.6,.4,2.6)]]
		HULL: return [[Vector3(0,.56,-1.2),Vector3(2.6,1.85,.26)]]
		RAIL: return [[Vector3(0,.48,-1.2),Vector3(2.6,.96,.16)]]
		POST: return [[Vector3(0,POST_HEIGHT*.5,0),Vector3(.24,POST_HEIGHT,.24)]]
		STAIRS:
			var center := Vector3(0,STEP.y*.5-.06,(RUN-STEP.z)*.5)
			return [[center,Vector3(1.7,.12,Vector2(RUN,STEP.y).length()),atan2(STEP.y,RUN)]]
		MAST: return [[Vector3(0,4.5,0),Vector3(.32,9,.32)]]
		WHEEL: return [[Vector3(0,.62,0),Vector3(.32,1.24,.32)]]
		LOAD: return [[Vector3(0,.55,0),Vector3(1.2,1.1,1.2)]]
	return []

const LIBRARY = preload("res://art/ship/shipwright.glb")
const MESHES := ["Deck","Bulwark","Pillar","Companionway","Rail","Mast","Helm","Cargo","BoardingNet","Canvas"]
static var library := {}
static var timber: ShaderMaterial

static func finish() -> ShaderMaterial:
	if timber==null:
		timber = ShaderMaterial.new()
		timber.shader = preload("res://art/ship/finish.gdshader")
		timber.set_shader_parameter("oak",preload("res://art/ship/oak.png"))
		timber.set_shader_parameter("alloy",preload("res://art/ship/alloy.png"))
		timber.set_shader_parameter("canvas",preload("res://art/ship/canvas.png"))
		timber.set_shader_parameter("hemp",preload("res://art/ship/hemp.png"))
	return timber

static func model(kind: int,preview := false,cloth := false) -> MeshInstance3D:
	if library.is_empty():
		var source := LIBRARY.instantiate()
		for piece in source.find_children("*","MeshInstance3D"):
			library[piece.name] = piece.mesh
		source.free()
	var node := MeshInstance3D.new()
	node.mesh = library["Canvas" if cloth else MESHES[kind]]
	node.material_override = finish()
	if preview:
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.material_override = mat
		if kind==MAST:
			var sail := model(MAST,false,true)
			sail.material_override = mat
			sail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			node.add_child(sail)
	return node

func install(cell: Vector3i,kind: int,side: int,update := true):
	var visual := model(kind)
	if kind==MAST:
		var panel := model(kind,false,true)
		visual.add_child(panel)
		canvas_panels.append(panel)
		trim_canvas(panel)
	visual.position = point(cell)
	visual.rotation.y = 0. if kind==MAST else side*PI/2
	add_child(visual)
	var nodes := [visual]
	for item in parts(kind):
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = item[1]
		shape.shape = box
		shape.transform = visual.transform*Transform3D(Basis(Vector3.RIGHT,item[2] if item.size()>2 else 0.),item[0])
		add_child(shape)
		nodes.append(shape)
	if kind==FLOOR:
		forms.erase(cell.y)
	if kind in [FLOOR,STAIRS] and not layers.has(cell.y+1):
		forms.erase(cell.y+1)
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
	if part.kind in [FLOOR,STAIRS] and not layers.has(part.cell.y+1):
		forms.erase(part.cell.y+1)
	if part.kind==HULL and layers.has(part.cell.y):
		geometry_dirty = true
	if part.kind==MAST:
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
			p.y += 4 if part.kind==MAST else .65
			if part.kind==MAST:
				sails += 1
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
			masts.append(panel.get_parent().position)
		if masts!=last_masts:
			last_masts = masts.duplicate()
			var top_level: int = layers.keys().max()
			var rig := outline(top_level)
			stays.mesh = null if masts.is_empty() else rig.standing_rigging(masts,top_level,form)
			brace_limits = {} if masts.is_empty() else rig.brace_limits
			turn_yards(0.,0.)
		probes.clear()
		for sample in form.samples:
			probes.append(sample[0])
		# Structural timber and ballast scale with enclosed volume.
		var ballast := form.volume*228.
		load_moment += form.centroid*Vector3(1,.65,1)*ballast
		weight += ballast
	mass = weight
	# A mast always adds speed. Its weight still affects draft and balance.
	var hull_tonnes := (weight-sails*MASS[MAST])/1000.
	var size_factor := .7+.4/(1.+hull_tonnes/12.)
	cruise_speed = (BASE_SPEED+STACK_BONUS*log(float(sails)))*size_factor if sails>0 else 0.
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = load_moment/weight

const Wake = preload("res://wake.gd")
var wake: Wake

func _exit_tree():
	if is_instance_valid(ocean) and ocean is Node and ocean.is_inside_tree():
		clear_waterline()
		if wake and ocean.has_method("_get_shader_material"):
			var mat: ShaderMaterial = ocean._get_shader_material()
			if mat:
				mat.set_shader_parameter("wash_count",0)
				mat.set_shader_parameter("wash_shape",Vector4.ZERO)

func clear_waterline():
	if ocean and ocean.has_method("_get_shader_material"):
		var mat: ShaderMaterial = ocean._get_shader_material()
		if mat:
			mat.set_shader_parameter("hull_limits",Vector2.ZERO)

func _process(dt: float):
	if ocean and ocean.has_method("_get_shader_material"):
		var mat: ShaderMaterial = ocean._get_shader_material()
		if form or not freeze:
			mat.set_shader_parameter("world_to_hull",global_transform.affine_inverse())
		if not freeze and not wake:
			wake = Wake.new()
			add_child(wake)
		if wake:
			wake.advance(self,mat,dt)

	if sails==0:
		return
	# Turn the yard and cloth together. Project wind onto the beam so
	# crossing a headwind sweeps through center instead of flipping sides.
	var wind: Vector2 = ocean.wind_direction.normalized()
	var beam := Vector2(global_basis.x.x,global_basis.x.z).normalized()
	var target := -asin(clampf(wind.dot(beam),-1.,1.))
	target = clampf(target,-MAX_BRACE,MAX_BRACE)*smoothstep(0.,.2,throttle)
	turn_yards(target,dt)

func turn_yards(target: float,dt: float):
	var blend := 1.-exp(-3.*dt)
	for panel in canvas_panels:
		var mast: Node3D = panel.get_parent()
		var limits: Vector2 = brace_limits.get(mast.position,Vector2.ONE*MAX_BRACE)
		var goal := clampf(target,-limits.x,limits.y)
		mast.rotation.y = clampf(lerpf(mast.rotation.y,goal,blend),-limits.x,limits.y)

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
	var anchor := point(part.cell)+normal*1.46+Vector3.UP*1.53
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
				anchor = p+normal*.22
	return [anchor,normal]

func net_pose(anchor: Vector3,normal: Vector3,drop: float) -> Transform3D:
	var axes := Basis(Vector3.UP,atan2(normal.x,normal.z))
	return Transform3D(axes.scaled_local(Vector3(1,drop/3.,1)),anchor)

# Attach each eye independently to the closest point on this removable
# panel. A curved rail can slope both in height and away from the net.
func net_fixings(cell: Vector3i,side: int,pose: Transform3D) -> MeshInstance3D:
	var paths := []
	var lift := Vector3.UP*cell.y*STEP.y
	if layers.has(cell.y):
		paths = outline(cell.y).rail_paths[key(cell,side)]
	else:
		var center := point(cell)+Vector3(DIR[side])*1.185+Vector3.UP*1.459-lift
		paths.append([center-pose.basis.x,center+pose.basis.x])
	var lines := SurfaceTool.new()
	lines.begin(Mesh.PRIMITIVE_TRIANGLES)
	lines.set_smooth_group(-1)
	for sign_x in [-1,1]:
		var eye := pose*Vector3(.66*sign_x,.09,0)
		var seat := Vector3.ZERO
		var best := INF
		for path in paths:
			var pt := Geometry3D.get_closest_point_to_segment(eye,path[0]+lift,path[1]+lift)
			if pt.distance_squared_to(eye)<best:
				best = pt.distance_squared_to(eye)
				seat = pt
		var top := seat+Vector3.UP*.126
		var along := pose.basis.x
		Hull.tube(lines,seat-Vector3.UP*.019,top,.042,Hull.IRON)
		Hull.tube(lines,top-along*.108,top+along*.108,.033,Hull.IRON)
		for s in [-1,1]:
			var lead: Vector3 = top+along*s*.034
			var end: Vector3 = eye+along*s*.018
			var turn := lead.lerp(end,.55)-Vector3.UP*.016
			var twine := Color("a88861")
			var back := end+Vector3.UP*.037
			Hull.tube(lines,lead,turn,.017,twine)
			Hull.tube(lines,turn,back,.017,twine)
			# Take the lashing over the iron eye, through it and back.
			var previous := back
			for j in range(1,9):
				var angle := TAU*j/8.
				var knot := end+.037*(Vector3.UP*cos(angle)+pose.basis.z*sin(angle))
				Hull.tube(lines,previous,knot,.017,twine)
				previous = knot
	lines.generate_normals()
	lines.generate_tangents()
	var fixings := MeshInstance3D.new()
	fixings.mesh = lines.commit()
	fixings.material_override = finish()
	fixings.transform = pose.affine_inverse()
	return fixings

func install_net(cell: Vector3i,side: int,anchor: Vector3,normal: Vector3,drop: float,paid: int):
	var visual := model(NET)
	visual.transform = net_pose(anchor,normal,drop)
	visual.add_child(net_fixings(cell,side,visual.transform))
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
