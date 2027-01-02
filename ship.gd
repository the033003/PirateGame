extends RigidBody3D

enum { FLOOR, HULL, POST, STAIRS, RAIL, MAST, WHEEL, LOAD }
const NAMES := ["Deck","Hull","Post","Stairs","Rail","Mast","Wheel","Cargo"]
const STEP := Vector3(2.6,2.4,2.6)
const DIR := [Vector3i.FORWARD,Vector3i.LEFT,Vector3i.BACK,Vector3i.RIGHT]
const WOOD := Color("9e542c")
const LIGHT := Color("c5854a")
const DARK := Color("53291b")
const GOLD := Color("e2ab48")
const BLUE := Color("185164")
const MASS := [480,185,70,165,65,410,100,1500]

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
	panel.position.y = 8.*(1.-panel.scale.y)

var rudder := 0.0
var sealed := false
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
			list.append([Vector3(0,1,0),Vector3(.24,2,.24),DARK,true])
			for y in [.12,1.88]:
				list.append([Vector3(0,y,0),Vector3(.39,.24,.39),GOLD])
		STAIRS:
			for i in 12:
				list.append([Vector3(0,.2*i+.12,1.19-.21667*i),Vector3(1.7,.16,.22),LIGHT.darkened(.09*(i%2))])
			list.append([Vector3(0,1.14,0),Vector3(1.7,.12,3.54),null,false,atan2(2.4,2.6)])
		MAST:
			list.append([Vector3(0,4.5,0),Vector3(.32,9,.32),DARK,true])
			for y in [.3,2.6,8.5]:
				list.append([Vector3(0,y,0),Vector3(.4,.2,.4),GOLD])
			list.append([Vector3(0,8,0),Vector3(7.5,.18,.18),WOOD])
			for i in 16:
				var t := (i+.5)/16.
				list.append([Vector3(0,8-5*t,-.15-.8*sin(t*PI)),Vector3(7-1.2*t,.34,.06),Color("a33326") if i in [0,15] else Color("ffecbf"),false,atan(.8*PI*cos(t*PI)/5)])
		WHEEL:
			list.append([Vector3(0,.62,0),Vector3(.32,1.24,.32),WOOD,true])
			for i in 8:
				var a := i*PI/4
				list.append([Vector3(.52*sin(a),1.22+.52*cos(a),.22),Vector3(.45,.09,.1),GOLD,false,0.,-a])
				list.append([Vector3(.35*sin(a),1.22+.35*cos(a),.22),Vector3(.065,.78,.08),DARK,false,0.,-a])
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
		if kind==MAST and not preview and (item[1].z<.1)!=cloth:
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

func install(cell: Vector3i,kind: int,side: int):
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
		if item[2]!=null and (item.size()<4 or not item[3]):
			continue
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = item[1]
		shape.shape = box
		shape.transform = visual.transform*Transform3D(Basis(Vector3.RIGHT,item[4] if item.size()>4 else 0.),item[0])
		add_child(shape)
		nodes.append(shape)
	if kind==MAST:
		visual.rotation.y = sail_angle
	pieces.append({"kind":kind,"cell":cell,"side":side,"nodes":nodes})
	refresh()

func undo():
	remove_piece(pieces.size()-1)

func remove_piece(index: int):
	var part: Dictionary = pieces.pop_at(index)
	if part.kind==MAST:
		canvas_panels.erase(part.nodes[0].get_child(0))
	for node in part.nodes:
		remove_child(node)
		node.queue_free()
	refresh()

func refresh():
	decks.clear()
	edges.clear()
	fittings.clear()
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
	mass = weight
	# A mast always adds speed. Its weight still affects draft and balance.
	var hull_tonnes := (weight-sails*MASS[MAST])/1000.
	var size_factor := .7+.4/(1.+hull_tonnes/12.)
	cruise_speed = (BASE_SPEED+STACK_BONUS*log(float(sails)))*size_factor if sails>0 else 0.
	center_of_mass_mode = CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = load_moment/weight

func _process(dt: float):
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
	if freeze:
		return
	var wet := 0
	for probe in probes:
		var offset: Vector3 = basis*probe
		var p := position+offset
		var depth: float = ocean.get_wave_height(Vector2(p.x,p.z))-p.y
		if depth<=0:
			continue
		wet += 1
		var speed := (linear_velocity+angular_velocity.cross(offset-basis*center_of_mass)).y
		# One sample covers a quarter of a deck tile. Open rafts only
		# displace their timber. Continuous sides add reserve displacement.
		var lift := clampf(depth-.12*speed,0,1.7 if sealed else .4)
		apply_force(Vector3.UP*10055*1.69*lift,offset)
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
