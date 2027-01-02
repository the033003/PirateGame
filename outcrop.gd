extends RefCounted
# Island-local geometry built on the worker. Each block is a closed shell.
# Keep its rings in angular order so even chipped edges cannot cross.
var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var indices := PackedInt32Array()
var blocks := PackedInt32Array()
const FORMS = preload("res://art/island/stone_forms.json")
var face_starts := PackedInt32Array()
var forms: Array[PackedVector3Array] = []
var rng := RandomNumberGenerator.new()

func build(placements: Array[Transform3D], heights: PackedFloat32Array, width: int, step: float, key: int) -> void:
	for rows in FORMS.data:
		var form := PackedVector3Array()
		for v in rows:
			form.append(Vector3(v[0],v[1],v[2]))
		forms.append(form)
	rng.seed = key ^ 64236
	for placement in placements:
		add_block(placement,heights,width,step)

func add_block(frame: Transform3D, heights: PackedFloat32Array, width: int, step: float) -> void:
	var center := frame.origin
	var extent := frame.basis.get_scale()
	var cliff := extent.y>1.
	var count := 24 if cliff else 14
	var start := vertices.size()
	blocks.append(start)
	face_starts.append(indices.size()/3)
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
	var tone := rng.randf_range(.84,1.05)
	var bedding := rng.randf_range(-.19,.19)
	var shear := rng.randf_range(-.16,.16)
	var rake := rng.randf_range(-.12,.12)
	var form_id := rng.randi_range(0,7)+(8 if cliff else 0)
	var form := forms[form_id]
	var rows := (form.size()-2)/count
	var orientation := frame.basis.orthonormalized()
	for i in form.size()-2:
		var row := i/count
		var v := form[i]
		var h := maxf(v.y,0.)
		var normal := Vector3(v.x,1.65*pow(h,4),v.z)
		v += Vector3(shear,bedding*v.x,rake)*h
		var p := frame*v
		if row==0:
			p.y = foot
		elif v.y<0.:
			# Continue fractures down the exposed side of the rock.
			p.y = lerpf(center.y,foot,-v.y)
		var sample := Vector2(p.x,p.z)/step+Vector2.ONE*(width-1)*.5
		var cell := Vector2i(sample.floor()).clampi(0,width-2)
		var t := sample-Vector2(cell)
		var j := cell.y*width+cell.x
		var ground := lerpf(lerpf(heights[j],heights[j+1],t.x),
			lerpf(heights[j+width],heights[j+width+1],t.x),t.y)
		var clearance := (p.y-ground)/minf(extent.y,1.6)
		var contact := smoothstep(-.18,.44,clearance)
		var groove := smoothstep(.51,.85,Vector2(v.x,v.z).length())
		var shade := lerpf(.57,1.,contact)
		if cliff and row<rows-2:
			shade *= lerpf(.68,1.,groove)
		point(p,orientation*normal,tone,shade)
	var base := vertices.size()
	point(Vector3(center.x,foot,center.z),Vector3.DOWN,tone,.5)
	point(frame*Vector3(shear,1.04,rake),Vector3.UP,tone,1.)
	var last := base-count
	for i in count:
		var j := (i+1)%count
		for row in rows-1:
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
	result[Mesh.ARRAY_INDEX] = indices
	return result
