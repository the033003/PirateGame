extends RefCounted
# Island-local geometry built on the worker. Each block is a closed shell.
# Keep its rings in angular order so even chipped edges cannot cross.
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()
var blocks := PackedInt32Array()
const SMALL_RADIUS := .35
var loose := {}
var ranges := {}
var ore := {}
var fixed_indices := PackedInt32Array()
var rng := RandomNumberGenerator.new()

func build(placements: Array[Transform3D], heights: PackedFloat32Array, width: int, step: float, key: int) -> void:
	rng.seed = key ^ 64236
	for i in placements.size():
		var placement := placements[i]
		var first := indices.size()
		add_block(placement,heights,width,step)
		# Preserve the original RNG sequence and exact shell geometry. Only
		# hand-sized blocks get independent render and collision lifetimes.
		var extent := placement.basis.get_scale().abs()
		if maxf(extent.x,maxf(extent.y,extent.z))<=SMALL_RADIUS:
			var start := blocks[i]
			var faces := indices.slice(first)
			for j in faces.size():
				faces[j]-=start
			var shell := []
			shell.resize(Mesh.ARRAY_MAX)
			shell[Mesh.ARRAY_VERTEX] = vertices.slice(start)
			shell[Mesh.ARRAY_NORMAL] = normals.slice(start)
			shell[Mesh.ARRAY_COLOR] = colors.slice(start)
			shell[Mesh.ARRAY_INDEX] = faces
			loose[i] = shell
		else:
			ranges[i] = Vector2i(fixed_indices.size(),indices.size()-first)
			if i%4==0:
				ore[i] = true
				for j in range(blocks[i],colors.size()):
					colors[j].b = 1.
			fixed_indices.append_array(indices.slice(first))

func add_block(frame: Transform3D, heights: PackedFloat32Array, width: int, step: float) -> void:
	var center := frame.origin
	var extent := frame.basis.get_scale()
	var cliff := extent.y>1.
	var count := 15 if cliff else 11
	var start := vertices.size()
	blocks.append(start)
	# Use the lowest terrain vertex in all cells under the footprint. This
	# bounds every interpolated height, even on the downhill side of a ledge.
	var radius := maxf(extent.x,extent.z)*1.6
	var grid := Vector2(center.x,center.z)/step+Vector2.ONE*(width-1)*.5
	var low := Vector2i((grid-Vector2.ONE*radius/step).floor()).clampi(0,width-1)
	var high := Vector2i((grid+Vector2.ONE*radius/step).ceil()).clampi(0,width-1)
	var foot := center.y
	for z in range(low.y,high.y+1):
		for x in range(low.x,high.x+1):
			foot = minf(foot,heights[z*width+x])
	foot -= .38
	var tone := rng.randf_range(.67,1.)
	var bedding := rng.randf_range(-.19,.19)
	var shear := rng.randf_range(-.16,.16)
	var phase := rng.randf_range(0.,TAU)
	var notch := rng.randi_range(0,count-1)
	var orientation := frame.basis.orthonormalized()
	var exponent := rng.randf_range(.58,.85) if cliff else rng.randf_range(.78,1.)
	var directions := PackedVector3Array()
	for i in count:
		var a := TAU*(i+rng.randf_range(-.18,.18))/count
		var d := Vector3(cos(a),0,sin(a))
		var scale := rng.randf_range(.89,1.05)
		if i==notch:
			scale *= .64
		directions.append(d.sign()*Vector3(pow(absf(d.x),exponent),0.,pow(absf(d.z),exponent))*scale)
	# Lower apron, broken bedding seam, cap bevel and tilted crown.
	var profile: Array[Vector2] = [Vector2(.95,-1.),Vector2(1.,.03),Vector2(.91,.39),Vector2(.83,.44),Vector2(.96,.5),Vector2(.87,.84),Vector2(.66,.98)]
	if not cliff:
		profile = [Vector2(.76,-1.),Vector2(1.,.04),Vector2(.94,.43),Vector2(.72,.8),Vector2(.4,.97)]
	# Some faces split across a bedding plane, others taper or step back.
	var fault := rng.randf()
	if cliff and fault<.38:
		profile = [Vector2(.91,-1.),Vector2(1.03,.06),Vector2(.97,.38),Vector2(.85,.73),Vector2(.57,.94)]
	elif cliff and fault<.7:
		profile = [Vector2(.95,-1.),Vector2(1.,.03),Vector2(.98,.4),Vector2(.74,.45),Vector2(.7,.8),Vector2(.52,.97)]
	# The narrow secondary cut crosses only the windward part of a face.
	var cut := rng.randf_range(.15,.3)
	var split := rng.randf_range(-.14,.12)
	var bevel := rng.randf_range(.78,1.12)
	var rake := rng.randf_range(-.12,.12)
	for row in profile.size():
		var band: Vector2 = profile[row]
		for i in count:
			var d := directions[i]
			var h := band.y
			if cliff and row>=2 and row<profile.size()-2:
				h += split+.06*sin(phase+2.7*d.x+d.z)
			var r := band.x*rng.randf_range(.96,1.04)
			if cliff and row>0 and row<profile.size()-1:
				var fracture := maxf(0.,cos(phase+TAU*i/count+h*.89))
				r *= 1.-cut*pow(fracture,12.)-.042*sin(h*15.+phase)
			var v := d*r
			if row>=profile.size()-2:
				v *= bevel
			v.x += shear*maxf(0.,h)
			v.z += rake*maxf(0.,h)
			v.y = h+(bedding*d.x+.075*sin(phase+d.z*3.))*maxf(h,0.)
			var p := frame*v
			if row==0:
				p.y = foot
			var occlusion := .67 if cliff and fault>=.7 and row==3 else (.72 if row==0 else .98)
			point(p,orientation*(d+Vector3.UP*pow(maxf(h,0.),4.)*2.),tone,occlusion)
	var base := vertices.size()
	point(Vector3(center.x,foot,center.z),Vector3.DOWN,tone,.5)
	point(frame*Vector3(shear,1.04,rake),Vector3.UP,tone,1.)
	var last := base-count
	for i in count:
		var j := (i+1)%count
		for row in profile.size()-1:
			var a := start+row*count+i
			var b := start+row*count+j
			indices.append_array(PackedInt32Array([a,b,a+count,b,b+count,a+count]))
		indices.append_array(PackedInt32Array([base,start+j,start+i,base+1,last+i,last+j]))

func point(p: Vector3, n: Vector3, tone: float, occlusion: float) -> void:
	vertices.append(p)
	normals.append(n.normalized())
	colors.append(Color(tone,occlusion,0.,1.))

func mesh_arrays() -> Array:
	var result := []
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_VERTEX] = vertices
	result[Mesh.ARRAY_NORMAL] = normals
	result[Mesh.ARRAY_COLOR] = colors
	result[Mesh.ARRAY_INDEX] = fixed_indices
	return result
