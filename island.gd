extends RefCounted
# One immutable result per worker job. All mesh and physics objects are
# created on the main thread after joining the job.
const N := 305
const STEP := 2.0
const HALF_SIZE := (N-1)*STEP*.5
const FLOOR_Y := -56.0
const SHELF_WIDTH := 20.0
const SLOPE_WIDTH := 104.0
var heights := PackedFloat32Array()
var arrays := []
var lods := {}
var geology := preload("res://outcrop.gd").new()
var stones: Array[Transform3D] = []
var bushes: Array[Transform3D] = []
var canopies: Array[Transform3D] = []
var tufts: Array[Transform3D] = []
var trees: Array[Transform3D] = []
var offset := Vector3.ZERO
var style := 0
var pickups: Array[Vector3] = []
var spawn := Vector3.ZERO

func generate(key: int, home: bool) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = key
	if not home:
		offset = Vector3(rng.randf_range(-121,121), 0, rng.randf_range(-121,121))
	var noise := FastNoiseLite.new()
	noise.seed = key
	noise.frequency = 0.009
	noise.fractal_octaves = 3
	var relief := rng.randf_range(0.32,1.25) if not home else 0.94
	var angle := rng.randf_range(-PI,PI)
	var bend := rng.randf_range(-1.12,1.12)
	var width := rng.randf_range(42,84) if not home else 75.0
	# An independent profile stream lets the landing island use every shape.
	style = posmod(key-hash(Vector3i(0,1337,0)),6) if home else rng.randi_range(0,5)
	match style:
		1:
			width *= 0.69
			relief *= 0.31
		2:
			relief = 1.28
			bend *= 0.32
		3:
			bend = 1.19 if bend>0 else -1.19
			width *= 0.8
		4: # ring reef
			width = rng.randf_range(26,43)
			relief = .24
		5: # broad table island
			width = 87
			relief = .56
	var peaks: Array[Vector2] = []
	var radii := PackedFloat32Array()
	for j in (13 if style==4 else 7):
		var t := (j-3)*0.333
		peaks.append(Vector2(t*94, bend*(t*t-0.38)*82 + rng.randf_range(-13,13)).rotated(angle))
		if style==4:
			peaks[j] = Vector2(91,0).rotated(angle+j*TAU/13)
		var radius := width * rng.randf_range(0.63,1.14)
		if (style==1 and j%2==1) or (style==4 and j==0):
			radius *= 0.24
		radii.append(radius)
	# Reserve a full shelf and slope around even the longest bent spine.
	var reach := 0.0
	for j in peaks.size():
		reach = maxf(reach,peaks[j].length()+radii[j])
	var fit := minf(1.,(HALF_SIZE-SHELF_WIDTH-SLOPE_WIDTH-4.)/reach)
	for j in peaks.size():
		peaks[j] *= fit
		radii[j] *= fit
	heights.resize(N*N)
	for z in N:
		for x in N:
			var p := Vector2(x,z)*STEP - Vector2.ONE*HALF_SIZE
			var a := noise.get_noise_2dv(p)
			var b := noise.get_noise_2dv(p+Vector2(720,315))
			var q := p + Vector2(a,b)*23
			var inland := -INF
			var base := -INF
			for j in peaks.size():
				inland = maxf(inland,radii[j]-q.distance_to(peaks[j]))
				base = maxf(base,radii[j]-p.distance_to(peaks[j]))
			# Fade out small coves offshore so the deep contours stay smooth.
			inland = lerpf(inland+a*15,base,smoothstep(12.,SHELF_WIDTH+SLOPE_WIDTH,-base))
			if inland < -SHELF_WIDTH:
				# Match the beach grade and level out just beneath the shared floor.
				var t := clampf((-inland-SHELF_WIDTH)/SLOPE_WIDTH,0.,1.)
				var depth := lerpf(-.116*SHELF_WIDTH,FLOOR_Y-.25,smoothstep(0.,1.,t))
				heights[z*N+x] = depth-.116*SLOPE_WIDTH*t*(1.-t)*(1.-t)
				continue
			# A broad sandy apron gives way to spurs along the warped spine.
			var cliff := smoothstep(0.13,0.52,b)
			var ridge := 1.0-absf(noise.get_noise_2dv(p*0.74+q*0.12))
			var h := inland*0.116
			var strata := noise.get_noise_2dv(p*2.8+Vector2(55,-80))
			var uplift := maxf(0,inland-21+cliff*17)*relief
			var massif := smoothstep(18,39,inland+cliff*25+strata*8)
			var ledge := smoothstep(.18,.27,b+strata*.28+a*.24)
			var escarpment := (smoothstep(22,29,inland+strata*10) if style==5 else ledge)
			h += uplift*(.15+ridge*.16)+massif*(4.+ridge*5.)*relief
			h += escarpment*smoothstep(3,20,inland)*relief*(14.+strata*8.)
			h += strata*(.26+massif*2.2)*smoothstep(-1,5,h)
			heights[z*N+x] = h
	smooth_slopes()
	erode()
	if home:
		prepare_landing()
	build_mesh(key)

func prepare_landing() -> void:
	# Prefer a natural terrace. Guarantee a walkable patch on low reef islands.
	var best := -INF
	var site := (N*N-1)>>1
	for i in heights.size():
		if heights[i]<.45 or i<5*N or i>=heights.size()-5*N:
			continue
		var x := i%N
		var z := i/N
		var slope := maxf(absf(heights[i+1]-heights[i-1]),absf(heights[i+N]-heights[i-N]))
		var shore := minf(minf(heights[i-3],heights[i+3]),minf(heights[i-N*3],heights[i+N*3]))
		var score := z*STEP-absf(x*STEP-HALF_SIZE)*.32-absf(heights[i]-2.45)*6.-slope*5.
		score -= maxf(0.,1.1-shore)*16.+maxf(0.,2.1-heights[i])*50.
		if score>best:
			site=i
			best=score
	var level := maxf(2.45,heights[site])
	for z in range(-4,5):
		for x in range(-4,5):
			var i := site+z*N+x
			var blend := smoothstep(1.42,4.2,Vector2(x,z).length())
			heights[i] = lerpf(level,heights[i],blend)
	spawn = Vector3((site%N)*STEP-HALF_SIZE,level,(site/N)*STEP-HALF_SIZE)

func smooth_slopes() -> void:
	var src := heights.duplicate()
	for i in range(N+1,N*N-N-1):
		heights[i] = (src[i]*2+src[i-1]+src[i+1]+src[i-N]+src[i+N])/6

func erode() -> void:
	# Route runoff down the steepest neighbor in descending elevation order.
	var order: Array[int] = []
	for i in heights.size():
		if heights[i] > 0:
			order.append(i)
	order.sort_custom(func(a,b): return heights[a] > heights[b])
	var flow := PackedFloat32Array()
	flow.resize(N*N)
	flow.fill(1.0)
	var cuts := PackedFloat32Array()
	cuts.resize(N*N)
	for i in order:
		var target := i
		var slope := 0.0
		for d in [-N-1,-N,-N+1,-1,1,N-1,N,N+1]:
			var drop := (heights[i]-heights[i+d]) / (2.0 if abs(d)==N or abs(d)==1 else 2.828)
			if drop > slope:
				slope = drop
				target = i+d
		if target != i:
			flow[target] += flow[i]
			var amount := minf(heights[i]*0.13,0.32*sqrt(flow[i])*minf(slope,1.5))
			cuts[i] += amount
			cuts[target] -= amount*0.28
	for i in order:
		heights[i] -= cuts[i]

func indices(stride: int) -> PackedInt32Array:
	var result := PackedInt32Array()
	for z in range(0,N-1,stride):
		for x in range(0,N-1,stride):
			var i := z*N+x
			var k := i+N*stride
			result.append_array(PackedInt32Array([i,i+stride,k,k,i+stride,k+stride]))
	return result

# Offset roots from the grid and sample the corresponding terrain triangle.
func plant_root(i: int, p: Vector3, stream: RandomNumberGenerator) -> Vector3:
	var x := stream.randf_range(-.42,.42)
	var z := stream.randf_range(-.42,.42)
	var a := i + (-1 if x<0 else 0) + (-N if z<0 else 0)
	var f := x-floorf(x)
	var g := z-floorf(z)
	var h := heights[a]*(1.-f-g)+heights[a+1]*f+heights[a+N]*g
	if f+g>1.:
		h = heights[a+N+1]*(f+g-1.)+heights[a+1]*(1.-g)+heights[a+N]*(1.-f)
	return Vector3(p.x+x*STEP,h,p.z+z*STEP)

func build_mesh(key: int) -> void:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = key ^ 93771
	var choose_spawn := spawn==Vector3.ZERO
	var best := -INF
	var highest := Vector3.DOWN*100
	var cover := FastNoiseLite.new()
	cover.seed = key ^ 663
	cover.frequency = 0.055
	var roots := RandomNumberGenerator.new()
	roots.seed = key ^ 91883
	var fracture := RandomNumberGenerator.new()
	fracture.seed = key ^ 13391
	var dune := RandomNumberGenerator.new()
	dune.seed = key ^ 3229
	var forest := RandomNumberGenerator.new()
	forest.seed = key ^ 18003
	var scatter := RandomNumberGenerator.new()
	scatter.seed = key ^ 5432
	for i in heights.size():
		var x := i%N
		@warning_ignore("integer_division")
		var z := i/N
		var p := Vector3(x*STEP-HALF_SIZE,heights[i],z*STEP-HALF_SIZE)
		var n := Vector3.UP
		if x>0 and x<N-1 and z>0 and z<N-1:
			n = Vector3(heights[i-1]-heights[i+1],2*STEP,heights[i-N]-heights[i+N]).normalized()
		if p.y>highest.y:
			highest = p
		verts.append(p)
		normals.append(n)
		if choose_spawn and p.y>1.95 and p.y<6 and n.y>0.92:
			var score := p.z - absf(p.x)*0.32 - absf(p.y-2.4)*3
			if score>best:
				best = score
				spawn = p
		if p.y<=-1.8:
			continue
		var patch := cover.get_noise_2d(p.x,p.z)
		if p.y>2.05 and p.y<10 and n.y>.83 and patch>-.15 and dune.randf()<.52:
			var size := dune.randf_range(.56,1.55)
			tufts.append(Transform3D(Basis(Vector3.UP,dune.randf()*TAU).scaled(Vector3.ONE*size),plant_root(i,p,roots)-Vector3.UP*.12))
		if p.y>4.1 and n.y>.76 and patch>-.09 and forest.randf()<.19:
			var scale := forest.randf_range(.55,1.29)
			canopies.append(Transform3D(Basis(Vector3.UP,forest.randf()*TAU).scaled(Vector3.ONE*scale),plant_root(i,p,roots)-Vector3.UP*(.52*scale)))
		if p.y>-1.8 and p.y<55 and scatter.randf()<.23:
			var turn := Basis(Vector3.UP,scatter.randf()*TAU)
			if (n.y<.74 and patch>-.38) or (p.y<2.1 and patch>.25):
				var size := scatter.randf_range(.18,.88) if p.y<2.1 else scatter.randf_range(1.22,3.1)
				if n.y<.74:
					turn = Basis(Vector3.UP,atan2(n.x,n.z)+patch*.42)
				var dims := Vector3(fracture.randf_range(.78,1.38),fracture.randf_range(.44,.86),.85+patch*.35)
				if n.y<.74 and p.y>=2.1:
					dims = Vector3(fracture.randf_range(1.28,1.95),fracture.randf_range(.86,1.36),fracture.randf_range(.72,1.13))
				stones.append(Transform3D(turn.scaled_local(dims*size),p))
				# Smaller fragments share the local bedding and sit on their
				# own terrain sample instead of hanging off the parent.
				if fracture.randf()<(.19 if n.y<.74 else .39):
					var side := 1 if fracture.randf()<.5 else -1
					var next := i+side
					var contact := Vector3(p.x+side*STEP,heights[next],p.z)
					var rubble := size*fracture.randf_range(.31,.61)
					stones.append(Transform3D(turn.scaled_local(Vector3(1.,.79,.81)*rubble),contact))
			elif p.y>2.6 and n.y>0.73 and patch>-.23:
				var size := scatter.randf_range(.43,1.22)
				bushes.append(Transform3D(turn.scaled(Vector3(1.1,1,1)*size),plant_root(i,p,roots)-Vector3.UP*.18))
		if p.y>2.3 and p.y<28 and n.y>0.86 and rng.randf()<(0.16 if p.y<10 else 0.022):
			var size := rng.randf_range(0.55,1.35)
			trees.append(Transform3D(Basis(Vector3.UP,rng.randf()*TAU).scaled(Vector3.ONE*size),plant_root(i,p,roots)-Vector3.UP*(.31*size)))
	if choose_spawn and best == -INF:
		spawn = highest
	canopies = canopies.filter(func(t): return t.origin.distance_to(spawn)>9)
	bushes = bushes.filter(func(t): return t.origin.distance_to(spawn)>8)
	stones = stones.filter(func(t):
		var delta: Vector3 = t.origin-spawn
		var size: Vector3 = t.basis.get_scale()
		return Vector2(delta.x,delta.z).length()>3.0+maxf(size.x,size.z)*1.6)
	geology.build(stones,heights,N,STEP,key)
	scatter_pickups(key)
	clear_covered_roots()
	trees = trees.filter(func(t): return t.origin.distance_to(spawn)>6)
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices(1)
	lods = {0.48:indices(2), 1.35:indices(4), 3.2:indices(8)}

func scatter_pickups(key: int) -> void:
	# Use a separate stream so pickup density never changes trees or geology.
	var stream := RandomNumberGenerator.new()
	stream.seed = key ^ 58213
	for z in range(5,N-6,6):
		for x in range(5,N-6,6):
			var gx := x+stream.randi_range(0,4)
			var gz := z+stream.randi_range(0,4)
			var i := gz*N+gx
			if heights[i]<1.35 or heights[i]>14.:
				continue
			if absf(heights[i-1]-heights[i+1])+absf(heights[i-N]-heights[i+N])>.95:
				continue
			var p := Vector3(gx*STEP-HALF_SIZE,heights[i],gz*STEP-HALF_SIZE)
			if p.distance_to(spawn)>5.:
				pickups.append(p)

# Index only nearby rocks for each plant. Root positions are in island space.
func clear_covered_roots() -> void:
	var occupied := {}
	for stone in stones:
		var dims := stone.basis.get_scale()
		var radius := maxf(dims.x,dims.z)*1.25
		var center := Vector2(stone.origin.x,stone.origin.z)
		var lo := Vector2i(((center-Vector2.ONE*radius)/4.).floor())
		var hi := Vector2i(((center+Vector2.ONE*radius)/4.).floor())
		var inverse := stone.affine_inverse()
		for z in range(lo.y,hi.y+1):
			for x in range(lo.x,hi.x+1):
				var cell := Vector2i(x,z)
				if not occupied.has(cell):
					occupied[cell] = []
				occupied[cell].append(inverse)
	var exposed := func(plant: Transform3D) -> bool:
		var pos := plant.origin
		var cell := Vector2i((Vector2(pos.x,pos.z)/4.).floor())
		if occupied.has(cell):
			for inverse in occupied[cell]:
				var local: Vector3 = inverse*pos
				if local.y<1.14 and Vector2(local.x,local.z).length_squared()<1.27:
					return false
		return true
	pickups = pickups.filter(func(p): return exposed.call(Transform3D(Basis.IDENTITY,p)))
	# Reserve the base of each trunk for its roots and eventual stump.
	# Candidate order and the independent pickup stream stay deterministic.
	var trunks := {}
	trees = trees.filter(func(t): return exposed.call(t) and clear_root(t,.54,trunks,true))
	canopies = canopies.filter(func(t): return exposed.call(t) and clear_root(t,.78,trunks,true))
	bushes = bushes.filter(func(t): return exposed.call(t) and clear_root(t,.64,trunks,false))
	tufts = tufts.filter(func(t): return t.origin.distance_to(spawn)>3 and exposed.call(t))

func clear_root(frame: Transform3D, width: float, trunks: Dictionary, reserve: bool) -> bool:
	var p := Vector2(frame.origin.x,frame.origin.z)
	var radius := frame.basis.x.length()*width
	var cell := Vector2i((p/3.).floor())
	for x in range(cell.x-1,cell.x+2):
		for y in range(cell.y-1,cell.y+2):
			for other: Vector3 in trunks.get(Vector2i(x,y),[]):
				if p.distance_squared_to(Vector2(other.x,other.z)) < (radius+other.y)**2:
					return false
	if reserve:
		if not trunks.has(cell):
			trunks[cell] = []
		trunks[cell].append(Vector3(p.x,radius,p.y))
	return true
