extends RefCounted
# One immutable result per worker job. All mesh and physics objects are
# created on the main thread after joining the job.
const N := 193
const STEP := 2.0
var heights := PackedFloat32Array()
var arrays := []
var lods := {}
var stones: Array[Transform3D] = []
var bushes: Array[Transform3D] = []
var trees: Array[Transform3D] = []
var offset := Vector3.ZERO
var style := 0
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
	# The home island keeps a long sheltered beach. Other cells can form
	# a low reef chain, a steep broken spine or a hooked headland.
	style = 0 if home else rng.randi_range(0,5)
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
	heights.resize(N*N)
	for z in N:
		for x in N:
			var p := Vector2(x,z)*STEP - Vector2.ONE*192
			var a := noise.get_noise_2dv(p)
			var b := noise.get_noise_2dv(p+Vector2(720,315))
			var q := p + Vector2(a,b)*23
			var inland := -300.0
			for j in peaks.size():
				inland = maxf(inland,radii[j]-q.distance_to(peaks[j]))
			inland = minf(inland + a*15, (182-maxf(absf(p.x),absf(p.y)))*1.6)
			# A broad sandy apron gives way to spurs along the warped spine.
			var cliff := smoothstep(0.13,0.52,b)
			var ridge := 1.0-absf(noise.get_noise_2dv(p*0.74+q*0.12))
			var h := inland*0.116 + minf(inland+19,0)*0.48
			var strata := noise.get_noise_2dv(p*2.8+Vector2(55,-80))
			var uplift := maxf(0,inland-21+cliff*17)*relief
			var massif := smoothstep(18,39,inland+cliff*25+strata*8)
			var ledge := smoothstep(.18,.27,b+strata*.28+a*.24)
			var escarpment := (smoothstep(22,29,inland+strata*10) if style==5 else ledge)
			h += uplift*(.15+ridge*.16)+massif*(4.+ridge*5.)*relief
			h += escarpment*smoothstep(3,20,inland)*relief*(14.+strata*8.)
			h += strata*(.26+massif*2.2)*smoothstep(-1,5,h)
			# Always submerge the boundary beyond the optical depth of the water.
			var edge := smoothstep(158,192,maxf(absf(p.x),absf(p.y)))
			heights[z*N+x] = lerpf(maxf(-48,h),-56,edge)
	smooth_slopes()
	erode()
	build_mesh(key)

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

func build_mesh(key: int) -> void:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = key ^ 93771
	var best := -INF
	var highest := Vector3.DOWN*100
	var cover := FastNoiseLite.new()
	cover.seed = key ^ 663
	cover.frequency = 0.055
	var scatter := RandomNumberGenerator.new()
	scatter.seed = key ^ 5432
	for i in heights.size():
		var x := i%N
		@warning_ignore("integer_division")
		var z := i/N
		var p := Vector3(x*STEP-192,heights[i],z*STEP-192)
		var n := Vector3.UP
		if x>0 and x<N-1 and z>0 and z<N-1:
			n = Vector3(heights[i-1]-heights[i+1],2*STEP,heights[i-N]-heights[i+N]).normalized()
		if p.y>highest.y:
			highest = p
		verts.append(p)
		normals.append(n)
		if p.y>1.95 and p.y<6 and n.y>0.92:
			var score := p.z - absf(p.x)*0.32 - absf(p.y-2.4)*3
			if score>best:
				best = score
				spawn = p
		var patch := cover.get_noise_2d(p.x,p.z)
		if p.y>-1.8 and p.y<32 and patch>0.02 and scatter.randf()<0.16:
			var turn := Basis(Vector3.UP,scatter.randf()*TAU)
			if (n.y<0.74 or p.y<2.1) and patch>0.18:
				var size := scatter.randf_range(.25,1.45) if p.y<2.1 else scatter.randf_range(1.25,3.3)
				stones.append(Transform3D(turn.scaled(Vector3(1.34,1.18 if n.y<.74 else .67,1)*size),p))
			elif p.y>3.1 and n.y>0.73:
				var size := scatter.randf_range(0.6,2.5)
				bushes.append(Transform3D(turn.scaled(Vector3(1.3,1,1)*size),p))
		if p.y>2.3 and p.y<28 and n.y>0.86 and rng.randf()<(0.105 if p.y<11 else 0.045):
			var size := rng.randf_range(0.55,1.35)
			trees.append(Transform3D(Basis(Vector3.UP,rng.randf()*TAU).scaled(Vector3.ONE*size),p-Vector3.UP*0.33))
	if best == -INF:
		spawn = highest
	bushes = bushes.filter(func(t): return t.origin.distance_to(spawn)>8)
	stones = stones.filter(func(t): return t.origin.distance_to(spawn)>6)
	trees = trees.filter(func(t): return t.origin.distance_to(spawn)>6)
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices(1)
	lods = {0.48:indices(2), 1.35:indices(4), 3.2:indices(8)}
