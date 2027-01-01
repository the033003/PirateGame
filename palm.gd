extends RefCounted
# Shared low-poly plant meshes. UV.x is the wind weight, UV.y marks foliage.
var st := SurfaceTool.new()

func point(p: Vector3, color: Color, wind := 0.0, leaf := 0.0, atlas := Vector2.ZERO) -> void:
	st.set_uv2(atlas)
	st.set_color(color.srgb_to_linear())
	st.set_uv(Vector2(wind,leaf))
	st.add_vertex(p)

func stem(a: Vector3,b: Vector3,r: float,s: float) -> void:
	for i in 7:
		var d := Vector3.RIGHT.rotated(Vector3.UP,TAU*i/7)
		var e := Vector3.RIGHT.rotated(Vector3.UP,TAU*(i+1)/7)
		var bark := Color("795032").lerp(Color("ae875a"),.15*(i%4))
		var verts := [a+d*r,a+e*r,b+d*s,b+d*s,a+e*r,b+e*s]
		for j in 6:
			var u := (i+(1 if j in [1,4,5] else 0))/7.
			var v: Vector3 = verts[j]
			point(v,bark,0.,0.,Vector2(u,v.y*.62))

func fronds(top: Vector3,ground: bool) -> void:
	for i in (10 if ground else 16):
		var d := Vector3.RIGHT.rotated(Vector3.UP,i*2.4)
		var side := d.cross(Vector3.UP)
		var sun := i/(10. if ground else 16.)
		var base := Color("125040").lerp(Color("8dbd30"),sun)
		var length := (1.62 if ground else 4.25)*(1.-sun*.43)
		var rise := (2.6+sun*1.9 if ground else 3.65+sun*3.6)
		var steps := 4 if ground else 6
		var a := top
		for j in range(1,steps+1):
			var t := float(j)/steps
			var b := top+d*length*t+Vector3.UP*t*(rise-t*(2.2 if ground else 6.2))
			var width := (.26 if ground else .64)*sin(PI*(t-.45/steps))
			for sign_side in [-1.,1.]:
				var wing: Vector3 = side*sign_side*width+Vector3.DOWN*width*.46
				var c := a+wing+(b-a)*(.1 if ground else .54)
				var e := b+wing*.88+(b-a)*.35 if j<steps else b
				var tint := base.lerp(Color("d2d74a"),.16*t)
				var verts := [a,b,c,c,b,e]
				for k in (6 if j<steps else 3):
					var v: Vector3 = verts[k]
					var across: float = .5+(.5*sign_side if k in [2,3,5] else 0.)
					var along := t-(1./steps if k in [0,2,3] else 0.)
					point(v,tint,top.distance_to(v)*.043,1.,Vector2(across,along))
			a=b

# Fan-shaped branches carry small overlapping leaf sprays. The uneven
# outer tips give a broken silhouette without transparent billboard cards.
func crown(center: Vector3, size: Vector3, tint: Color) -> void:
	for k in 28:
		var dir := Vector3.RIGHT.rotated(Vector3.UP,k*2.39996)
		var side := dir.cross(Vector3.UP)
		var h := float(k)/27.
		var reach := sqrt(1.-h*h)
		var root := center+Vector3.UP*(h-.42)*size.y
		var mid := root+(dir*reach*.65+Vector3.UP*.36)*size
		var tip := root+(dir*reach+Vector3.UP*(.18+.14*sin(k*5.)))*size
		var wing := side*(.88+.19*cos(k*2.))
		var shade := tint.lerp(Color("123929"),.62*(1.-h))
		for hand in [-1.,1.]:
			var edge: Vector3 = mid+wing*hand+Vector3.DOWN*.32
			var split: Vector3 = edge.lerp(tip,.34)+dir*.24+Vector3.DOWN*.18
			for v in [root,mid,edge,mid,tip,split,mid,split,edge]:
				var local: Vector3 = v-root
				point(v,shade,.035+local.length()*.025,2.,Vector2(local.dot(side)*.5+.5,local.dot(dir)*.52))

func grass_clump() -> void:
	for i in 22:
		var dir := Vector3.RIGHT.rotated(Vector3.UP,2.4*i)
		var root := dir*(.024+.012*i)-Vector3.UP*.075
		var width := dir.cross(Vector3.UP)*(.034+.014*sin(i*4.6))
		var height := .57+.19*cos(i*4.)
		var mid := root+dir*(.028+.004*i)+Vector3.UP*height*.65
		var tip := root+dir*(.125+.016*i)+Vector3.UP*height
		var hue := Color("6b842c").lerp(Color("d4bf6a"),.48+.38*sin(i))
		var verts := [root-width,root+width,mid-width*.65,mid-width*.65,root+width,mid+width*.65,mid-width*.65,mid+width*.65,tip]
		for j in verts.size():
			var v: Vector3 = verts[j]
			var t := (v.y-root.y)/height
			point(v,Color("40531a").lerp(hue,t),t*t*.085,1.,Vector2(float(j%2),t))

func create(kind: String) -> ArrayMesh:
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	match kind:
		"palm":
			var a := Vector3.ZERO
			for i in range(1,6):
				var t := i*.2
				var b := Vector3(2.05*sin(t*1.65),7.8*t,.33*t*t)
				stem(a,b,.33-(i-1)*.037,.33-i*.037)
				a=b
			fronds(a,false)
		"grass":
			grass_clump()
		"understory":
			fronds(Vector3.ZERO,true)
		"canopy":
			stem(Vector3.ZERO,Vector3(.25,2.45,0),.55,.28)
			stem(Vector3(.25,2.45,0),Vector3(-.17,5.8,0),.28,.14)
			for i in 5:
				var d := Vector3.RIGHT.rotated(Vector3.UP,i*2.4)
				var top := d*(1.6 if i<4 else .2)+Vector3.UP*(3.8+i*.58)
				stem(Vector3(.2,2.2+i*.42,0),top,.19,.08)
				crown(top,Vector3(2.35,2.03,2.3),Color("387b38").lerp(Color("81ac3a"),i*.16))
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://leaves.gdshader")
	mat.set_shader_parameter("bark",preload("res://textures/bark_willow.png"))
	mat.set_shader_parameter("bark_detail",preload("res://textures/bark_willow_surface.png"))
	mat.set_shader_parameter("leaf",preload("res://textures/forest_leaves_03.png"))
	mat.set_shader_parameter("leaf_detail",preload("res://textures/forest_leaves_03_surface.png"))
	st.set_material(mat)
	st.generate_normals()
	return st.commit()
