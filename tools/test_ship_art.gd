extends SceneTree

const Hull = preload("res://hull.gd")
const Ship = preload("res://ship.gd")
var issues := 0
var checked := 0

# UV and normal splits duplicate vertices on export. Match geometric edges
# to 0.1 mm, allowing coincident closed solids where adjacent timbers meet.
func check_mesh(mesh: Mesh,label: String):
	checked += 1
	var unmatched := {}
	var vertices := mesh.get_faces()
	var degenerate := 0
	for i in range(0,vertices.size(),3):
		var a := vertices[i]
		var b := vertices[i+1]
		var c := vertices[i+2]
		if (b-a).cross(c-a).length_squared()<1.e-15:
			degenerate += 1
		for j in 3:
			var u := Vector3i((vertices[i+j]*10000).round())
			var v := Vector3i((vertices[i+(j+1)%3]*10000).round())
			var key := [u,v] if u<v else [v,u]
			if not unmatched.erase(key):
				unmatched[key] = true
	if not unmatched.is_empty() or degenerate or vertices.is_empty():
		issues += 1
		printerr(label," unmatched ",unmatched.size()," degenerate ",degenerate," sample ",unmatched.keys().slice(0,2))

func _initialize():
	var deck := Ship.model(Ship.FLOOR)
	for name in Ship.MESHES:
		check_mesh(Ship.library[name],name)
	deck.free()
	for layout in [[1],[3,3,3,3,3],[1,2,3,5,3,3,1],[2,4,3,2],[1,1,1],[5,5,5,5,5,5,5]]:
		var decks := {}
		for z in layout.size():
			var breadth: int = layout[z]
			for x in breadth:
				for y in 2:
					decks[Vector3i(x-breadth/2,y,z-layout.size()/2)] = true
		for level in 2:
			var hull := Hull.new(decks,level,level==0)
			var label := str(layout," deck ",level," ")
			check_mesh(hull.mesh,label+"shell")
			for id in hull.panels:
				check_mesh(hull.panels[id],label+str(id))
			check_mesh(hull.standing_rigging([Vector3.ZERO]),label+"stays")
	var partial := {}
	for z in range(-3,4):
		for x in range(-1,2):
			partial[Vector3i(x,0,z)] = true
			if z>0:
				partial[Vector3i(x,1,z)] = true
	var lower := Hull.new(partial,0,true)
	var upper := Hull.new(partial,1,false,[Vector3(0,0,1.3)],lower)
	check_mesh(upper.mesh,"quarterdeck")
	for id in upper.panels:
		check_mesh(upper.panels[id],"quarterdeck "+str(id))
	var start: Dictionary = upper.sections.front()
	if not is_equal_approx(start.z,1.3):
		printerr("Deck extends over the landing")
		issues += 1
	for paths in upper.rail_paths.values():
		for segment in paths:
			if absf(segment[0].z-1.3)<.25 and absf(segment[0].x)<1.:
				printerr("Rail blocks stair landing")
				issues += 1
	var ship := Ship.new()
	var pose := ship.net_pose(Vector3(0,1.53,-1.46),Vector3.FORWARD,3.5)
	var ties := ship.net_fixings(Vector3i.ZERO,0,pose)
	check_mesh(ties.mesh,"straight lashings")
	ties.free()
	ship.free()
	print(checked," ship meshes checked, ",issues," failures")
	quit(1 if issues else 0)
