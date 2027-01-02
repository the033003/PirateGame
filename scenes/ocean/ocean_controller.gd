@tool
extends Node3D
## Controls the ocean surface material and exposes wave parameters.
##
## The shader is the visual source of truth. This script mirrors the primary
## wave parameters for future buoyancy/gameplay sampling and exposes tuning.

const WAVE_COUNT := 6

@export_group("Scene References")
@export var water_mesh: MeshInstance3D

@export_group("Wind / Waves")
@export var wind_direction: Vector2 = Vector2(1.0, 0.2):
	set(value):
		wind_direction = value
		_sync_shader()
@export_range(0.0, 4.0, 0.01) var wind_speed: float = 0.9:
	set(value):
		wind_speed = value
		_sync_shader()
@export_range(0.0, 4.0, 0.01) var wave_height_scale: float = 1.0:
	set(value):
		wave_height_scale = value
		_sync_shader()
@export_range(0.0, 2.0, 0.01) var wave_choppiness: float = 0.85:
	set(value):
		wave_choppiness = value
		_sync_shader()
@export_range(0.0, 3.0, 0.01) var global_speed: float = 1.0:
	set(value):
		global_speed = value
		_sync_shader()
@export_range(0.0, 1000.0, 0.1) var time_offset: float = 0.0:
	set(value):
		time_offset = value
		_sync_shader()

@export_group("Shorebreak")
@export_range(0.,.35,.01) var breaker_height := .19:
	set(value):
		breaker_height = value
		_sync_shader()

@export_group("Water Appearance")
@export var deep_color: Color = Color(0.003, 0.040, 0.082, 1.0):
	set(value):
		deep_color = value
		_sync_shader()
@export var mid_color: Color = Color(0.010, 0.125, 0.215, 1.0):
	set(value):
		mid_color = value
		_sync_shader()
@export var shallow_color: Color = Color(0.04, 0.30, 0.42, 1.0):
	set(value):
		shallow_color = value
		_sync_shader()
@export_range(0.1, 40.0, 0.1) var shallow_depth_fade: float = 8.0:
	set(value):
		shallow_depth_fade = value
		_sync_shader()
@export_range(0.0, 5.0, 0.01) var absorption_strength: float = 1.35:
	set(value):
		absorption_strength = value
		_sync_shader()
@export_range(0.0, 1.0, 0.01) var roughness: float = 0.045:
	set(value):
		roughness = value
		_sync_shader()
@export_range(0.0, 2.0, 0.01) var specular_strength: float = 0.95:
	set(value):
		specular_strength = value
		_sync_shader()
@export_range(0.5, 8.0, 0.01) var fresnel_power: float = 5.2:
	set(value):
		fresnel_power = value
		_sync_shader()
@export_range(0.0, 2.0, 0.01) var fresnel_strength: float = 1.15:
	set(value):
		fresnel_strength = value
		_sync_shader()
@export var reflection_tint: Color = Color(0.78, 0.90, 1.0, 1.0):
	set(value):
		reflection_tint = value
		_sync_shader()
@export var horizon_tint: Color = Color(0.82, 0.90, 0.97, 1.0):
	set(value):
		horizon_tint = value
		_sync_shader()

@export_group("Foam")
@export var foam_color: Color = Color(0.94, 0.97, 0.99, 1.0):
	set(value):
		foam_color = value
		_sync_shader()
@export_range(0.0, 3.0, 0.01) var foam_amount: float = 1.25:
	set(value):
		foam_amount = value
		_sync_shader()
@export_range(0.5, 10.0, 0.01) var foam_sharpness: float = 2.2:
	set(value):
		foam_sharpness = value
		_sync_shader()
@export_range(0.0, 1.0, 0.01) var foam_smoothness: float = 0.38:
	set(value):
		foam_smoothness = value
		_sync_shader()
@export_range(0.0, 2.0, 0.01) var foam_trail_strength: float = 0.38:
	set(value):
		foam_trail_strength = value
		_sync_shader()

@export_group("Detail Normals")
@export_range(0.0, 1.0, 0.01) var detail_normal_strength: float = 0.08:
	set(value):
		detail_normal_strength = value
		_sync_shader()
@export_range(0.1, 30.0, 0.1) var detail_normal_scale: float = 2.0:
	set(value):
		detail_normal_scale = value
		_sync_shader()
@export_range(0.0, 2.0, 0.01) var detail_normal_speed: float = 0.24:
	set(value):
		detail_normal_speed = value
		_sync_shader()
@export_range(0.0, 1.0, 0.01) var micro_ripple_strength: float = 0.04:
	set(value):
		micro_ripple_strength = value
		_sync_shader()

@export_group("Subsurface / Scatter")
@export var sss_color: Color = Color(0.02, 0.42, 0.46, 1.0):
	set(value):
		sss_color = value
		_sync_shader()
@export_range(0.0, 3.0, 0.01) var sss_strength: float = 0.35:
	set(value):
		sss_strength = value
		_sync_shader()
@export_range(0.0, 2.0, 0.01) var backscatter_strength: float = 0.25:
	set(value):
		backscatter_strength = value
		_sync_shader()
@export_range(0.0, 4.0, 0.01) var sun_glint_strength: float = 1.0:
	set(value):
		sun_glint_strength = value
		_sync_shader()

@export_group("Debug")
@export_enum("Lit", "Normals", "Foam", "Height", "CrestMask") var debug_view: int = 0:
	set(value):
		debug_view = value
		_sync_shader()

@export_group("Shore / Interaction")
@export_range(0.0, 4.0, 0.01) var shore_foam_strength: float = 1.0:
	set(value):
		shore_foam_strength = value
		_sync_shader()
@export_range(0.1, 20.0, 0.1) var shore_foam_width: float = 4.0:
	set(value):
		shore_foam_width = value
		_sync_shader()
@export_range(0.0, 3.0, 0.01) var shore_break_strength: float = 0.8:
	set(value):
		shore_break_strength = value
		_sync_shader()
@export_range(0.0, 4.0, 0.01) var object_foam_strength: float = 1.0:
	set(value):
		object_foam_strength = value
		_sync_shader()
@export_range(0.0, 4.0, 0.01) var wake_strength_scale: float = 1.0:
	set(value):
		wake_strength_scale = value
		_sync_shader()
@export_range(0.0, 1.0, 0.01) var interaction_enabled: float = 1.0:
	set(value):
		interaction_enabled = value
		_sync_shader()

const MAX_INTERACTIONS := 8
var _interaction_sources: Array[Dictionary] = []
var _next_interaction_id: int = 1


# CPU samples must be local to each swimmer, independent of the render camera.
const Layout := preload("res://archipelago.gd")
const Island := preload("res://island.gd")
var shores := {}
var coast := Image.new()
var spray: MultiMeshInstance3D
var spray_material: ShaderMaterial

func create_spray() -> void:
	if Engine.is_editor_hint() or DisplayServer.get_name()=="headless":
		return
	spray = MultiMeshInstance3D.new()
	spray.name="ShoreSpray"
	var batch := MultiMesh.new()
	batch.transform_format=MultiMesh.TRANSFORM_3D
	batch.mesh=QuadMesh.new()
	batch.instance_count=48*48*3
	batch.custom_aabb=AABB(Vector3(-24,-5,-24),Vector3(48,10,48))
	spray.multimesh=batch
	spray.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	spray_material=ShaderMaterial.new()
	spray_material.shader=preload("res://scenes/ocean/spray.gdshader")
	spray_material.render_priority=1
	spray.material_override=spray_material
	spray.visible=false
	add_child(spray)

func sync_spray(mat: ShaderMaterial) -> void:
	if not spray_material:
		return
	spray.visible=not coast.is_empty() and interaction_enabled>.5 and breaker_height>0. and wave_height_scale>0.
	for key in ["wind_direction","wind_speed","wave_height_scale","wave_choppiness",
			"global_speed","time_offset","breaker_height","coast_map","coast_center","coast_extent"]:
		spray_material.set_shader_parameter(key,mat.get_shader_parameter(key))


func register_coast(cell: Vector2i, center: Vector3, heights: PackedFloat32Array) -> void:
	shores[cell]={"origin":Vector2(center.x,center.z),"heights":heights}

func unregister_coast(cell: Vector2i) -> void:
	shores.erase(cell)

func clear_coasts() -> void:
	shores.clear()

func set_coast(land: Node3D) -> void:
	var mat := _get_shader_material()
	coast = Image.new()
	mat.set_shader_parameter("has_coast",land!=null)
	if not land:
		sync_spray(mat)
		return
	var body := land.get_child(0) as StaticBody3D
	var shape := body.get_child(0).shape as HeightMapShape3D
	var coast_step := body.scale.x
	var coast_center := Vector2(land.position.x,land.position.z)
	coast = Image.create_from_data(shape.map_width,shape.map_depth,false,Image.FORMAT_RF,shape.map_data.to_byte_array())
	mat.set_shader_parameter("coast_map",ImageTexture.create_from_image(coast))
	mat.set_shader_parameter("coast_center",coast_center)
	mat.set_shader_parameter("coast_extent",coast_step*shape.map_width)
	sync_spray(mat)

func bed_height(xz: Vector2) -> float:
	var cell := Vector2i((xz/Layout.SPACING).round())
	if not shores.has(cell):
		return Island.FLOOR_Y
	var origin: Vector2=shores[cell].origin
	var samples: PackedFloat32Array=shores[cell].heights
	var p := (xz-origin)/Island.STEP+Vector2.ONE*((Island.N-1)*.5)
	var a := Vector2i(p.floor())
	if a.x<0 or a.y<0 or a.x>=Island.N-1 or a.y>=Island.N-1:
		return Island.FLOOR_Y
	var f := p-Vector2(a)
	var i := a.y*Island.N+a.x
	var lo := lerpf(samples[i],samples[i+1],f.x)
	var hi := lerpf(samples[i+Island.N],samples[i+Island.N+1],f.x)
	return maxf(Island.FLOOR_Y,lerpf(lo,hi,f.y))

var wave_clock := 0.0

func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	wave_clock += delta
	var material := _get_shader_material()
	if material:
		material.set_shader_parameter("wave_clock",wave_clock)
	if spray_material and spray.visible:
		spray_material.set_shader_parameter("wave_clock",wave_clock)

func _ready() -> void:
	if water_mesh == null:
		water_mesh = get_node_or_null("WaterMesh") as MeshInstance3D
	_ensure_material()
	create_spray()
	_sync_shader()


func _ensure_material() -> void:
	if water_mesh == null:
		return
	var mat := water_mesh.get_active_material(0)
	if mat == null:
		return
	# Ensure unique material edits don't leak unexpectedly when instanced in tools.
	if not mat.resource_local_to_scene:
		mat = mat.duplicate()
		mat.resource_local_to_scene = true
		water_mesh.set_surface_override_material(0, mat)


func _get_shader_material() -> ShaderMaterial:
	if water_mesh == null:
		water_mesh = get_node_or_null("WaterMesh") as MeshInstance3D
	if water_mesh == null:
		return null
	var mat := water_mesh.get_active_material(0)
	if mat is ShaderMaterial:
		return mat
	var override_mat := water_mesh.get_surface_override_material(0)
	if override_mat is ShaderMaterial:
		return override_mat
	return null


func _sync_shader() -> void:
	var mat := _get_shader_material()
	if mat == null:
		return

	mat.set_shader_parameter("wind_direction", wind_direction)
	mat.set_shader_parameter("wind_speed", wind_speed)
	mat.set_shader_parameter("wave_height_scale", wave_height_scale)
	mat.set_shader_parameter("breaker_height",breaker_height)
	mat.set_shader_parameter("wave_choppiness", wave_choppiness)
	mat.set_shader_parameter("global_speed", global_speed)
	mat.set_shader_parameter("time_offset", time_offset)
	sync_spray(mat)

	mat.set_shader_parameter("deep_color", deep_color)
	mat.set_shader_parameter("mid_color", mid_color)
	mat.set_shader_parameter("shallow_color", shallow_color)
	mat.set_shader_parameter("shallow_depth_fade", shallow_depth_fade)
	mat.set_shader_parameter("absorption_strength", absorption_strength)
	mat.set_shader_parameter("roughness", roughness)
	mat.set_shader_parameter("specular_strength", specular_strength)
	mat.set_shader_parameter("fresnel_power", fresnel_power)
	mat.set_shader_parameter("fresnel_strength", fresnel_strength)
	mat.set_shader_parameter("reflection_tint", reflection_tint)
	mat.set_shader_parameter("horizon_tint", horizon_tint)

	mat.set_shader_parameter("foam_color", foam_color)
	mat.set_shader_parameter("foam_amount", foam_amount)
	mat.set_shader_parameter("foam_sharpness", foam_sharpness)
	mat.set_shader_parameter("foam_smoothness", foam_smoothness)
	mat.set_shader_parameter("foam_trail_strength", foam_trail_strength)

	mat.set_shader_parameter("detail_normal_strength", detail_normal_strength)
	mat.set_shader_parameter("detail_normal_scale", detail_normal_scale)
	mat.set_shader_parameter("detail_normal_speed", detail_normal_speed)
	mat.set_shader_parameter("micro_ripple_strength", micro_ripple_strength)

	mat.set_shader_parameter("sss_color", sss_color)
	mat.set_shader_parameter("sss_strength", sss_strength)
	mat.set_shader_parameter("backscatter_strength", backscatter_strength)
	mat.set_shader_parameter("sun_glint_strength", sun_glint_strength)

	mat.set_shader_parameter("debug_view", debug_view)

	mat.set_shader_parameter("shore_foam_strength", shore_foam_strength)
	mat.set_shader_parameter("shore_foam_width", shore_foam_width)
	mat.set_shader_parameter("shore_break_strength", shore_break_strength)
	mat.set_shader_parameter("object_foam_strength", object_foam_strength)
	mat.set_shader_parameter("wake_strength_scale", wake_strength_scale)
	mat.set_shader_parameter("interaction_enabled", interaction_enabled)
	_sync_interactions_to_shader(mat)


# --- Wave sampling (mirror of primary shader waves) -------------------------
# The visual shader uses pure Gerstner displacement for the main waves plus
# analytical micro-ripple normals in fragment (no vertex-domain-warp).
# This sampler mirrors the Gerstner stack exactly for gameplay/buoyancy use.

class WaveDef:
	var direction: Vector2
	var wavelength: float
	var steepness: float
	var speed: float
	var amplitude: float

	func _init(dir: Vector2, wl: float, st: float, spd: float, amp: float) -> void:
		direction = dir.normalized()
		wavelength = wl
		steepness = st
		speed = spd
		amplitude = amp


func _get_wave_defs() -> Array[WaveDef]:
	var wd := wind_direction
	if wd.length() < 0.001:
		wd = Vector2(1.0, 0.0)
	wd = wd.normalized()
	var wp := Vector2(-wd.y, wd.x)

	var waves: Array[WaveDef] = []
	# Must match ocean.gdshader get_waves().
	waves.append(WaveDef.new(wd + wp * 0.08,      140.0, 0.12, 0.72, 1.60))
	waves.append(WaveDef.new(wd - wp * 0.28,       85.0, 0.10, 0.82, 0.75))
	waves.append(WaveDef.new(wd + wp * 0.45,       32.0, 0.10, 1.05, 0.22))
	waves.append(WaveDef.new(wd - wp * 0.60,       20.0, 0.09, 1.18, 0.12))
	waves.append(WaveDef.new(wd + wp * 0.85,        7.5, 0.07, 1.55, 0.035))
	waves.append(WaveDef.new(-wp + wd * 0.25,        4.2, 0.05, 1.90, 0.018))
	return waves


func get_wave_displacement(world_xz: Vector2, time_seconds: float = -1.0) -> Vector3:
	## Returns the primary Gerstner displacement (x,y,z) at a world XZ position.
	var t := time_seconds
	if t < 0.0:
		t = wave_clock
	t += time_offset

	var waves := _get_wave_defs()
	var disp := Vector3.ZERO
	var speed_factor := global_speed * wind_speed
	var steepness_scale := wave_choppiness

	for w in waves:
		var d := w.direction
		var k := TAU / w.wavelength
		var amp := w.amplitude * wave_height_scale
		var spd := w.speed * speed_factor
		var phase := k * d.dot(world_xz) + t * spd
		var c := cos(phase)
		var s := sin(phase)
		var q: float = clamp(w.steepness * steepness_scale, 0.0, 1.1)

		disp.x += q * amp * d.x * c
		disp.y += amp * s
		disp.z += q * amp * d.y * c

	var bed := bed_height(world_xz)
	var influence := smoothstep(-5.,-.1,bed)
	# Shoaling damps offshore swells. At the beach use a quick uprush,
	# a short high stand and a longer return. Mirror ocean.gdshader.
	if influence>0.:
		var swash := shore_surface(world_xz,bed,t)
		disp.y = lerpf(disp.y,disp.y*.115+swash,influence)
	return disp

# Shared with the water and spray shaders in surf.gdshaderinc.
func shore_surface(xz: Vector2, bed: float, t: float) -> float:
	var phase := swash_phase(xz,bed,t)
	var wash := smoothstep(0.,.29,phase)-smoothstep(.36,1.,phase)
	var ft := t/4.4-.48*bed-.46+.057*sin(xz.dot(Vector2(.25,-.17))+t*.36)+.026*sin(xz.dot(Vector2(.41,.53))-.42*t)
	var age := fposmod(ft+.5,1.)-.5
	var ridge := smoothstep(-.075,.006,age)*(1.-smoothstep(.006,.19,age))
	var zone := smoothstep(-1.85,-.76,bed)*(1.-smoothstep(-.20,.15,bed))
	var gain := .79+.21*cos(PI*floorf(ft+.5))
	var crest := breaker_height*zone*gain*ridge
	return wave_height_scale*(.91*wash-.28+.065*sin(t*.37)+crest/.56)

func swash_phase(xz: Vector2, bed: float, t: float) -> float:
	return fposmod(t/8.8-.139*clampf(bed,-5.,1.)+.042*sin(xz.dot(Vector2(.078,.059))+t*.29),1.)

func get_wave_height(world_xz: Vector2, time_seconds: float = -1.0) -> float:
	## Convenience: returns only the vertical wave displacement.
	return get_wave_displacement(world_xz, time_seconds).y


# --- Modular interaction sources -------------------------------------------
# Source dictionary keys:
#   id:int, pos:Vector2(world xz), radius:float, strength:float,
#   velocity:Vector2(world xz), kind:int (1=hull,2=wake,3=rock,4=generic), extra:float

func register_interaction_source(source: Dictionary) -> int:
	var s := source.duplicate(true)
	s["id"] = _next_interaction_id
	_next_interaction_id += 1
	s["pos"] = s.get("pos", Vector2.ZERO)
	s["radius"] = float(s.get("radius", 2.0))
	s["strength"] = float(s.get("strength", 1.0))
	s["velocity"] = s.get("velocity", Vector2.ZERO)
	s["kind"] = int(s.get("kind", 4))
	s["extra"] = float(s.get("extra", 0.0))
	_interaction_sources.append(s)
	_sync_shader()
	return int(s["id"])


func update_interaction_source(id: int, patch: Dictionary) -> bool:
	for i in range(_interaction_sources.size()):
		if int(_interaction_sources[i].get("id", -1)) == id:
			for k in patch.keys():
				_interaction_sources[i][k] = patch[k]
			_sync_shader()
			return true
	return false


func unregister_interaction_source(id: int) -> bool:
	for i in range(_interaction_sources.size()):
		if int(_interaction_sources[i].get("id", -1)) == id:
			_interaction_sources.remove_at(i)
			_sync_shader()
			return true
	return false


func clear_interaction_sources() -> void:
	_interaction_sources.clear()
	_sync_shader()


func get_interaction_sources() -> Array[Dictionary]:
	return _interaction_sources.duplicate(true)


# Keep the wire format small and independent of gameplay-only metadata.
func interaction_frame() -> PackedVector4Array:
	var frame := PackedVector4Array()
	for i in mini(MAX_INTERACTIONS,_interaction_sources.size()):
		var item := _interaction_sources[i]
		var p: Vector2=item.pos
		var v: Vector2=item.velocity
		frame.append(Vector4(p.x,p.y,item.radius,item.strength))
		frame.append(Vector4(v.x,v.y,item.kind,item.extra))
	return frame

func apply_interaction_frame(frame: PackedVector4Array) -> void:
	if frame==interaction_frame():
		return
	_interaction_sources.clear()
	for i in range(0,frame.size(),2):
		var a := frame[i]
		var b := frame[i+1]
		_interaction_sources.append({"pos":Vector2(a.x,a.y),"radius":a.z,"strength":a.w,
			"velocity":Vector2(b.x,b.y),"kind":int(b.z),"extra":b.w,"id":-1-i})
	_sync_interactions_to_shader(_get_shader_material())

func _sync_interactions_to_shader(mat: ShaderMaterial) -> void:
	var count := mini(_interaction_sources.size(), MAX_INTERACTIONS)
	mat.set_shader_parameter("interaction_count", count)
	var pos_radius: Array = []
	var vel_kind: Array = []
	pos_radius.resize(MAX_INTERACTIONS)
	vel_kind.resize(MAX_INTERACTIONS)
	for i in range(MAX_INTERACTIONS):
		if i < count:
			var src: Dictionary = _interaction_sources[i]
			var p: Vector2 = src.get("pos", Vector2.ZERO)
			var v: Vector2 = src.get("velocity", Vector2.ZERO)
			pos_radius[i] = Vector4(p.x, p.y, float(src.get("radius", 2.0)), float(src.get("strength", 1.0)))
			vel_kind[i] = Vector4(v.x, v.y, float(src.get("kind", 4)), float(src.get("extra", 0.0)))
		else:
			pos_radius[i] = Vector4(0, 0, 0, 0)
			vel_kind[i] = Vector4(0, 0, 0, 0)
	mat.set_shader_parameter("interaction_pos_radius", PackedVector4Array(pos_radius))
	mat.set_shader_parameter("interaction_vel_kind", PackedVector4Array(vel_kind))
