extends SceneTree

const Ship = preload("res://ship.gd")

# Capture actual rope runs as the hull generates the rigging.
class TestHull extends "res://hull.gd":
	var lines := PackedVector3Array()

	func beam_between(a: Vector3,b: Vector3,r: float,color: Color):
		if color==Color("42291d"):
			lines.append(a)
			lines.append(b)
		super(a,b,r,color)

func _initialize():
	var ship := Ship.new()
	var mast := Ship.model(Ship.MAST)
	var panel := Ship.model(Ship.MAST,false,true)
	mast.add_child(panel)
	ship.canvas_panels.append(panel)
	var cloth := panel.mesh.generate_triangle_mesh()
	var collisions := 0
	for shape in [[3,5,-1],[1,1,0],[3,3,1],[5,5,0],[3,5,-2]]:
		mast.position = Vector3(0,0,Ship.STEP.z*shape[2])
		var decks := {}
		for z in shape[1]:
			for x in shape[0]:
				decks[Vector3i(x-shape[0]/2,0,z-shape[1]/2)] = true
		var hull := TestHull.new(decks)
		hull.standing_rigging([mast.position])
		ship.brace_limits = hull.brace_limits
		for fraction in [1.,.75,.5,.2,.1,0.]:
			ship.throttle = fraction
			for angle in range(-60,61,2):
				ship.turn_yards(deg_to_rad(angle),5.)
				var local := (mast.transform*panel.transform).affine_inverse()
				for j in range(0,hull.lines.size(),2):
					if cloth.intersect_segment(local*hull.lines[j],local*hull.lines[j+1]):
						collisions += 1
						break
		print(shape," brace limits (degrees) ",hull.brace_limits[mast.position]*180./PI)
		if absf(mast.rotation.y)<.1:
			printerr("Sail stopped turning")
			collisions += 1
	mast.free()
	ship.free()
	print("Sail clearance failures: ",collisions)
	quit(1 if collisions else 0)
