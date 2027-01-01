extends RefCounted
# The anchor for each 3x3 region always exists. A chain grows from the
# anchor in two directions, occasionally bending to form a sheltered sound.
# Use integer region keys so visiting from either side yields the same map.
const SPACING := 790
const COMPASS := [Vector2i.RIGHT,Vector2i(1,1),Vector2i.DOWN,Vector2i(-1,1),
	Vector2i.LEFT,Vector2i(-1,-1),Vector2i.UP,Vector2i(1,-1)]

static func anchor(cell: Vector2i) -> Vector2i:
	return cell-Vector2i(posmod(cell.x+1,3)-1,posmod(cell.y+1,3)-1)

static func occupied(cell: Vector2i, world_seed: int) -> bool:
	var hub := anchor(cell)
	var d := cell-hub
	if d==Vector2i.ZERO:
		return true
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector3i(hub.x,world_seed ^ 16573,hub.y))
	var axis := rng.randi_range(0,7)
	var bend := rng.randi_range(-1,1)
	var count := rng.randf()
	if d==COMPASS[axis]:
		return true
	if count>.17 and d==COMPASS[(axis+4+bend)%8]:
		return true
	return count>.73 and d==COMPASS[(axis+2)%8]

static func center(cell: Vector2i, jitter: Vector3) -> Vector3:
	var d := cell-anchor(cell)
	# Pull satellites in toward the spine, leaving sailing lanes between groups.
	# Keep the entire 384 m terrain tile inside its own streaming cell.
	var shift := jitter*.81-Vector3(d.x,0,d.y)*101.
	return Vector3(cell.x,0,cell.y)*SPACING+shift
