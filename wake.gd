extends MultiMeshInstance3D

# A fixed history in world space keeps old wash in place during turns.
const COUNT := 18
const LIFE := 5.
const DROPS := 720
var history := PackedVector4Array()
var elapsed := 0.
var phase := 0.
var revision := -1
var bow := Vector3.ZERO
var stern := Vector3.ZERO
var beam := 0.
var hull_width := 0.
var seeds := PackedVector4Array()

func _ready():
	var drop := SphereMesh.new()
	drop.radial_segments = 5
	drop.rings = 2
	var white := StandardMaterial3D.new()
	white.albedo_color = Color(.9,.99,1.)
	white.emission_enabled = true
	white.emission = Color(.34,.41,.44)
	white.roughness = .35
	drop.material = white
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = drop
	multimesh.instance_count = DROPS
	multimesh.visible_instance_count = 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	for i in DROPS:
		seeds.append(Vector4(rng.randf(),rng.randf(),rng.randf(),rng.randf()))

func measure(ship):
	revision = ship.revision
	var bounds := AABB()
	var first := true
	for cell in ship.decks:
		if cell.y!=0:
			continue
		var p: Vector3 = ship.point(cell)
		var tile := AABB(p-ship.STEP*.5,ship.STEP)
		bounds = tile if first else bounds.merge(tile)
		first = false
	hull_width = bounds.size.x
	beam = hull_width*.5
	bow = Vector3(bounds.get_center().x,0,bounds.position.z)
	stern = Vector3(bow.x,0,bounds.end.z)
	if ship.form:
		var a: Dictionary = ship.form.sections.front()
		var b: Dictionary = ship.form.sections.back()
		bow = Vector3(a.mid,0,a.z)
		stern = Vector3(b.mid,0,b.z)
		beam = b.half

func advance(ship,mat: ShaderMaterial,dt: float):
	if revision!=ship.revision:
		measure(ship)
	var speed: float = 0. if ship.freeze else -ship.linear_velocity.dot(ship.global_basis.z)
	var drive := smoothstep(.35,9.,speed)
	var p: Vector3 = ship.to_global(stern)
	var now := Vector4(p.x,p.z,0.,drive)
	elapsed += dt
	for i in history.size():
		history[i].z += dt
	while history.size() and history[-1].z>=LIFE:
		history.resize(history.size()-1)
	if elapsed>=LIFE/(COUNT-2):
		elapsed = 0.
		if drive>0 or (not history.is_empty() and history[0].w>0):
			history.insert(0,now)
	# A stop marker only separates two runs. Retire it with the older run.
	while history.size() and history[-1].w==0.:
		history.resize(history.size()-1)
	if history.size()>COUNT-1:
		history.resize(COUNT-1)
	var path := history.duplicate()
	if drive>0:
		path.insert(0,now)
	mat.set_shader_parameter("wash_count",path.size())
	if path.size()>0:
		var zone := Rect2(Vector2(path[0].x,path[0].y),Vector2.ZERO)
		for v in path:
			zone = zone.expand(Vector2(v.x,v.y))
		var tip: Vector3 = ship.to_global(bow)
		zone = zone.expand(Vector2(tip.x,tip.z)).grow(maxf(beam,hull_width)+16.)
		mat.set_shader_parameter("wash_zone",Vector4(zone.position.x,zone.position.y,zone.end.x,zone.end.y))
		path.resize(COUNT)
		mat.set_shader_parameter("wash_path",path)
	mat.set_shader_parameter("wash_shape",Vector4(beam,drive,bow.z,stern.z))
	mat.set_shader_parameter("wash_center",bow.x)
	spray(ship,drive,dt)

func spray(ship,drive: float,dt: float):
	var count := 0
	phase += dt
	if drive>0:
		# Follow the outside of each station throughout the arc. Even when
		# turning, no droplet can drift inboard through the widening bow.
		var stations: Array = ship.form.sections if ship.form else []
		for side in [-1,1]:
			var contact := bow
			if ship.form:
				var section: Dictionary = stations[6]
				contact = Vector3(section.mid+side*section.half,0,section.z)
			else:
				contact.x += side*beam
			var w: Vector3 = ship.to_global(contact)
			var surface: float = ship.ocean.get_wave_height(Vector2(w.x,w.z))
			var water := surface-w.y
			var pressure := drive*smoothstep(-ship.hull_depth-.12,-ship.hull_depth*.55,water)
			for i in int(DROPS*.5*pressure):
				var seed_value := seeds[i+(DROPS/2 if side>0 else 0)]
				# Most water peels off in short fans. Fine drops escape
				# above the fan, with longer flights and thinner streaks.
				var height := seed_value.y*seed_value.y
				var u := fposmod(phase/(.32+.54*height)+seed_value.x,1.)
				var point := contact
				if ship.form:
					var index := .95+seed_value.w*3.8+u*(4.+height*3.)
					var a: Dictionary = stations[int(index)]
					var b: Dictionary = stations[int(index)+1]
					point.x = lerpf(a.mid+side*a.half,b.mid+side*b.half,index-int(index))
					point.z = lerpf(a.z,b.z,index-int(index))
				else:
					point.z += u*minf(3.,stern.z-bow.z)
				point.x += side*(.23+u*(.42+seed_value.z*1.88)*pressure)
				var pulse := .88+.12*sin(phase*8.+side*.5+seed_value.w*3.)
				point.y = water-.055+4.*u*(1.-u)*(.3+(.35+1.72*height)*pressure*pulse)
				var size := (.055+.109*seed_value.z)*(1.-height*.68)*(1.-u*.8)
				var axis := Vector3(side*.93,(1.-2.*u)*(.9+2.5*height),1.).normalized()
				var axes := Basis(Quaternion(Vector3.UP,axis)).scaled_local(Vector3(size,size*(2.65-u),size))
				multimesh.set_instance_transform(count,Transform3D(axes,point))
				count += 1
	multimesh.visible_instance_count = count
