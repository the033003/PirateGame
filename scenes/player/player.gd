extends CharacterBody3D
# Input and presentation stay local. simulate() consumes one fixed-step command
# on the offline player, authoritative host and predicting client alike.
signal mode_changed(mode: String)

@export_group("Movement")
@export var walk_speed := 5.4
@export var sprint_speed := 8.1
@export var acceleration := 62.0
@export var step_height := .29
@export var braking := 92.0
@export var air_acceleration := 19.0
@export var jump_velocity := 6.7
@export var gravity := 21.0
@export var swim_speed := 3.4
@export var fly_speed := 18.0
@export var mouse_sensitivity := .002
@export var camera_pivot: Node3D
@export var camera: Camera3D

var ocean: Node3D
var local := true
var flight_allowed := true
var _input_enabled := false
var _fly_mode := false
var _spawn_transform: Transform3D
var swimming := false
var deck_in_reach := false
var on_ship_deck := false
var deck_height := 0.
var climbing_from_water := false
var grounded := false
# Horizontal air control is relative to the velocity at takeoff.
var launch_motion := Vector2.ZERO
var grace := 0.
var buffered := 0.
var pitch := 0.
var eye_offset := Vector3.ZERO

func _ready() -> void:
	camera_pivot = $CameraPivot
	camera = $CameraPivot/Camera3D
	camera.current = local
	set_process_unhandled_input(local)
	# Crew share a deck without pushing each other or blocking spawn queries.
	collision_layer = 2
	collision_mask = 1
	floor_snap_length = .32
	floor_constant_speed = true
	floor_stop_on_slope = true
	floor_max_angle = deg_to_rad(46.)
	# Godot skips automatic inheritance when a wall is still touching the
	# capsule on takeoff. Apply the floor velocity once ourselves instead.
	platform_on_leave = CharacterBody3D.PLATFORM_ON_LEAVE_DO_NOTHING
	set_spawn_here()

func set_spawn_here() -> void:
	_spawn_transform = global_transform

func face_heading(heading: float) -> void:
	pitch = 0.
	camera_pivot.rotation.x = 0.
	rotation.y = heading

func set_input_enabled(enabled: bool) -> void:
	_input_enabled = enabled
	if local:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if enabled else Input.MOUSE_MODE_VISIBLE

func is_flying() -> bool:
	return _fly_mode

func set_flying(enabled: bool) -> void:
	_fly_mode = enabled and flight_allowed
	velocity = Vector3.ZERO
	reset_motor()
	mode_changed.emit("fly" if _fly_mode else "walk")

func reset_motor() -> void:
	launch_motion = Vector2.ZERO
	climbing_from_water = false
	on_ship_deck = false
	deck_in_reach = false
	grace = 0.
	buffered = 0.
	swimming = false
	grounded = false

func teleport_to(pos: Vector3) -> void:
	eye_offset=Vector3.ZERO
	global_position = pos
	velocity = Vector3.ZERO
	reset_motor()

func reset_to_spawn() -> void:
	teleport_to(_spawn_transform.origin)
	face_heading(_spawn_transform.basis.get_euler().y)

func _unhandled_input(event: InputEvent) -> void:
	if not local or not _input_enabled:
		return
	if event is InputEventMouseMotion:
		rotation.y = wrapf(rotation.y-event.screen_relative.x*mouse_sensitivity,-PI,PI)
		pitch = clampf(pitch-event.screen_relative.y*mouse_sensitivity,-1.49,1.49)
		camera_pivot.rotation.x = pitch
	elif flight_allowed and event.is_action_pressed("fly_toggle"):
		set_flying(not _fly_mode)

# XY movement, yaw and a bitfield. Never accept a position from a peer.
const RUN := 1
const JUMP := 2
const UP := 4
const DOWN := 8

func read_command() -> Vector4:
	if not _input_enabled:
		return Vector4(0,0,rotation.y,0)
	var axis := Input.get_vector("move_left","move_right","move_forward","move_back")
	var flags := 0
	if Input.is_action_pressed("sprint"): flags |= RUN
	if Input.is_action_just_pressed("jump"): flags |= JUMP
	if Input.is_action_pressed("jump"): flags |= UP
	if Input.is_action_pressed("descend"): flags |= DOWN
	return Vector4(axis.x,axis.y,rotation.y,flags)

func simulate(command: Vector4, dt: float, clock: float) -> void:
	var flags := int(command.w)
	var axis := Vector2(command.x,command.y).limit_length()
	var running := (flags & RUN)!=0
	rotation.y = command.z
	if _fly_mode:
		var direction := camera.global_basis*Vector3(axis.x,0,axis.y)
		var vertical := int((flags & UP)!=0)-int((flags & DOWN)!=0)
		velocity = direction*fly_speed*(3. if running else 1.)+Vector3.UP*vertical*12.
		move_and_slide()
		return

	var water: float = ocean.get_wave_height(Vector2(position.x,position.z),clock) if ocean else -INF
	# Separate enter and leave thresholds to avoid toggling at every ripple.
	swimming = not on_ship_deck and water-position.y > (.48 if swimming else .78)
	if swimming and deck_in_reach and flags & JUMP and not climbing_from_water:
		# Kick clear of the water beside a ship. The capsule still needs
		# to clear the edge and move onto the deck under normal collision.
		climbing_from_water = true
		velocity.y = sqrt(2.*gravity*(maxf(0.,deck_height-position.y)+.72))+.2
		grounded = false
		grace = 0.
	if climbing_from_water:
		climbing_from_water = velocity.y>0. and not grounded
		if climbing_from_water:
			swimming = false
	grace = .095 if grounded else maxf(0.,grace-dt)
	buffered = .125 if flags & JUMP else maxf(0.,buffered-dt)
	var speed := sprint_speed if running else walk_speed
	var rate := acceleration
	var horizontal := Vector2(velocity.x,velocity.z)
	var wish := axis.rotated(-rotation.y)
	if swimming:
		grace = 0.
		buffered = 0.
		speed = swim_speed*(1.36 if running else 1.)
		rate = 18. if axis.is_zero_approx() else 14.
		velocity.y += ((water-1.-position.y)*40.-velocity.y*10.)*dt
		velocity.y = clampf(velocity.y,-5.,5.)
	else:
		if grounded:
			if axis.is_zero_approx() or horizontal.dot(wish)<0.:
				rate = braking
			velocity.y = 0.
		else:
			rate = 6. if axis.is_zero_approx() else air_acceleration
			velocity.y = maxf(velocity.y-gravity*dt,-45.)
		if grace>0. and buffered>0.:
			velocity.y = jump_velocity
			grace = 0.
			buffered = 0.
	var was_grounded := grounded
	var deck_velocity := get_platform_velocity() if grounded else Vector3.ZERO
	if swimming:
		launch_motion = Vector2.ZERO
	horizontal = horizontal.move_toward(wish*speed+launch_motion,rate*dt)
	velocity.x = horizontal.x
	velocity.z = horizontal.y
	if grounded and velocity.y==0. and not horizontal.is_zero_approx():
		try_step(Vector3(horizontal.x,0,horizontal.y)*dt)
	move_and_slide()
	# A pitching deck may still register contact during the takeoff frame.
	# Don't turn that contact into a landing while the jump is rising.
	grounded = is_on_floor() and not swimming and velocity.y<=0.
	if was_grounded and not grounded and not swimming:
		launch_motion = Vector2(deck_velocity.x,deck_velocity.z)
		velocity += Vector3(deck_velocity.x,maxf(deck_velocity.y,0.),deck_velocity.z)
	elif not was_grounded and not launch_motion.is_zero_approx() and is_on_wall():
		# A moving bulkhead blocks motion into it relative to the deck.
		# Sliding in world space can erase that component of the ship speed.
		for i in get_slide_collision_count():
			var hit := get_slide_collision(i)
			var normal := hit.get_normal()
			if absf(normal.y)>=cos(floor_max_angle):
				continue
			var n := Vector2(normal.x,normal.z).normalized()
			var carrier := launch_motion.dot(n)
			if carrier>=0. or hit.get_collider_velocity().dot(normal)>=0.:
				continue
			var wanted := carrier+maxf(0.,(horizontal-launch_motion).dot(n))
			var correction := n*(wanted-Vector2(velocity.x,velocity.z).dot(n))
			velocity += Vector3(correction.x,0,correction.y)
	if grounded and not was_grounded:
		# Return to deck-relative velocity before Godot carries us next tick.
		var landing_motion := get_platform_velocity()
		velocity.x -= landing_motion.x
		velocity.z -= landing_motion.z
		launch_motion = Vector2.ZERO
	if position.y < -80.:
		reset_to_spawn()

# Probe clearance above, across and down. Never step onto a wall or
# through a low ceiling. The ordinary slide still owns horizontal travel.
func try_step(motion: Vector3) -> void:
	var hit := KinematicCollision3D.new()
	if not test_move(global_transform,motion,hit) or hit.get_normal().y>=cos(floor_max_angle):
		return
	var lift := Vector3.UP*step_height
	if test_move(global_transform,lift):
		return
	var raised := global_transform.translated(lift)
	var probe := motion+motion.normalized()*.34
	if test_move(raised,probe):
		return
	if not test_move(raised.translated(probe),-lift,hit):
		return
	var rise := step_height+hit.get_travel().y
	if rise>.015 and hit.get_normal().y>=cos(floor_max_angle):
		global_position.y+=rise
		velocity.y=0.
		if local:
			eye_offset.y-=rise

func _process(dt: float) -> void:
	if local:
		eye_offset=eye_offset.limit_length(.38)*exp(-dt*21.)
		camera_pivot.position=Vector3.UP*1.65+global_basis.inverse()*eye_offset

func motor_state() -> Array:
	return [position,velocity,rotation.y,grounded,swimming,grace,buffered]

func restore_motor(state: Array) -> void:
	position = state[0]
	velocity = state[1]
	rotation.y = state[2]
	grounded = state[3]
	swimming = state[4]
	grace = state[5]
	buffered = state[6]
