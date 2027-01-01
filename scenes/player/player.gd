extends CharacterBody3D
## Playable character controller (prototype foundation).
## Modes: walk (default) and fly (developer cheat). Designed for extension.

signal mode_changed(mode: String)

@export_group("Movement")
@export var walk_speed: float = 6.0
@export var sprint_multiplier: float = 1.7
@export var jump_velocity: float = 6.5
@export var gravity: float = 18.0
@export var air_control: float = 0.85
@export var ground_acceleration: float = 18.0
@export var ground_friction: float = 14.0

@export_group("Flight")
@export var fly_speed: float = 18.0
@export var fly_fast_multiplier: float = 3.0
@export var fly_vertical_speed: float = 12.0

@export_group("Look")
@export var mouse_sensitivity: float = 0.002
@export var camera_pitch_min: float = -1.45
@export var camera_pitch_max: float = 1.45

@export_group("References")
@export var camera_pivot: Node3D
@export var camera: Camera3D

var ocean: Node3D
var _yaw: float = 0.0
var _pitch: float = 0.0
var _input_enabled: bool = true
var _fly_mode: bool = false
var _spawn_transform: Transform3D
var _settle := true
var _settle_time := 0.0

func _ready() -> void:
	_spawn_transform = global_transform
	_yaw = rotation.y
	if camera_pivot == null:
		camera_pivot = get_node_or_null("CameraPivot")
	if camera == null:
		camera = get_node_or_null("CameraPivot/Camera3D")
	capture_mouse(true)
	_settle = true
	_settle_time = 0.0

func set_spawn_transform(t: Transform3D) -> void:
	_spawn_transform = t
	_settle = true
	_settle_time = 0.0

func set_spawn_here() -> void:
	_spawn_transform = global_transform

func face_heading(heading: float) -> void:
	_pitch = 0.
	camera_pivot.rotation.x = 0.
	_yaw = heading
	rotation.y = heading

func capture_mouse(capture: bool) -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if capture else Input.MOUSE_MODE_VISIBLE

func set_input_enabled(enabled: bool) -> void:
	_input_enabled = enabled
	capture_mouse(enabled)

func is_flying() -> bool:
	return _fly_mode

func set_flying(enabled: bool) -> void:
	_fly_mode = enabled
	if _fly_mode:
		velocity = Vector3.ZERO
	mode_changed.emit("fly" if _fly_mode else "walk")

func toggle_fly() -> void:
	set_flying(not _fly_mode)

func teleport_to(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	_settle = true
	_settle_time = 0.0

func reset_to_spawn() -> void:
	global_transform = _spawn_transform
	velocity = Vector3.ZERO
	_settle = true
	_settle_time = 0.0

func _unhandled_input(event: InputEvent) -> void:
	if not _input_enabled:
		return
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		_yaw -= mm.relative.x * mouse_sensitivity
		_pitch -= mm.relative.y * mouse_sensitivity
		_pitch = clamp(_pitch, camera_pitch_min, camera_pitch_max)
		rotation.y = _yaw
		if camera_pivot:
			camera_pivot.rotation.x = _pitch
	elif event.is_action_pressed("fly_toggle"):
		toggle_fly()

func _physics_process(delta: float) -> void:
	if _fly_mode:
		_process_fly(delta)
	else:
		_process_walk(delta)
	# Safety net: if terrain not loaded yet and player fell through world, recover.
	if global_position.y < -80.0:
		global_position = _spawn_transform.origin + Vector3(0, 15.0, 0)
		velocity = Vector3.ZERO
		_settle = true
		_settle_time = 0.0

func _try_settle_on_terrain() -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var from := global_position + Vector3(0, 3.0, 0)
	var to := global_position + Vector3(0, -120.0, 0)
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.exclude = [self]
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	var hit_pos: Vector3 = hit.get("position", global_position)
	global_position = hit_pos + Vector3(0, 0.1, 0)
	velocity = Vector3.ZERO
	_settle = false
	return true

func _process_walk(delta: float) -> void:
	if _settle and not _fly_mode:
		_settle_time += delta
		velocity = Vector3.ZERO
		# Try to land on terrain collision once it's ready.
		if _try_settle_on_terrain():
			return
		# Timeout: release player so manual recovery/fly is possible.
		if _settle_time > 10.0:
			_settle = false
		else:
			return

	var sea: float = ocean.get_wave_height(Vector2(position.x,position.z)) if ocean else -INF
	var swimming := position.y < sea - 0.45
	if swimming:
		velocity.y += ((sea - 1.0 - position.y)*32 - velocity.y*8)*delta
	elif not is_on_floor():
		velocity.y -= gravity * delta

	if _input_enabled and is_on_floor() and Input.is_action_just_pressed("jump"):
		velocity.y = jump_velocity

	var input_dir := Vector2.ZERO
	if _input_enabled:
		input_dir = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := (transform.basis * Vector3(input_dir.x, 0, input_dir.y))
	direction.y = 0.0
	if direction.length() > 0.001:
		direction = direction.normalized()
	var speed := walk_speed * (0.58 if swimming else 1.0)
	if _input_enabled and Input.is_action_pressed("sprint"):
		speed *= sprint_multiplier

	if is_on_floor():
		if direction.length() > 0.001:
			velocity.x = move_toward(velocity.x, direction.x * speed, ground_acceleration * delta)
			velocity.z = move_toward(velocity.z, direction.z * speed, ground_acceleration * delta)
		else:
			velocity.x = move_toward(velocity.x, 0.0, ground_friction * delta)
			velocity.z = move_toward(velocity.z, 0.0, ground_friction * delta)
	else:
		if direction.length() > 0.001:
			velocity.x = move_toward(velocity.x, direction.x * speed, ground_acceleration * air_control * delta)
			velocity.z = move_toward(velocity.z, direction.z * speed, ground_acceleration * air_control * delta)

	move_and_slide()

func _process_fly(delta: float) -> void:
	var input_dir := Vector2.ZERO
	if _input_enabled:
		input_dir = Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := Vector3.ZERO
	if camera:
		var forward := -camera.global_transform.basis.z
		var right := camera.global_transform.basis.x
		direction = (right * input_dir.x + forward * (-input_dir.y))
	else:
		direction = (transform.basis * Vector3(input_dir.x, 0, input_dir.y))
	if direction.length() > 0.001:
		direction = direction.normalized()

	var speed := fly_speed
	if _input_enabled and Input.is_action_pressed("sprint"):
		speed *= fly_fast_multiplier

	var vertical := 0.0
	if _input_enabled:
		if Input.is_action_pressed("jump"):
			vertical += 1.0
		if Input.is_action_pressed("descend"):
			vertical -= 1.0

	velocity = direction * speed + Vector3.UP * vertical * fly_vertical_speed
	move_and_slide()
