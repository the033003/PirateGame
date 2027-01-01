extends RefCounted
# Shared low-poly plant meshes. UV.x is the wind weight, UV.y marks foliage.
var st := SurfaceTool.new()

func point(p: Vector3, color: Color, wind := 0.0, leaf := 0.0) -> void:
	st.set_color(color.srgb_to_linear())
	st.set_uv(Vector2(wind,leaf))
	st.add_vertex(p)

func stem(a: Vector3,b: Vector3,r: float,s: float) -> void:
	for i in 7:
		var d := Vector3.RIGHT.rotated(Vector3.UP,TAU*i/7)
		var e := Vector3.RIGHT.rotated(Vector3.UP,TAU*(i+1)/7)
		var bark := Color("795032").lerp(Color("ae875a"),.15*(i%4))
		for v in [a+d*r,a+e*r,b+d*s,b+d*s,a+e*r,b+e*s]:
			point(v,bark)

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
				for v in [a,b,c,c,b,e]:
					point(v,tint,top.distance_to(v)*.043,1.)
			a=b

func crown(center: Vector3, size: Vector3, tint: Color) -> void:
	for i in 8:
		var d := Vector3.RIGHT.rotated(Vector3.UP,TAU*i/8)
		var e := Vector3.RIGHT.rotated(Vector3.UP,TAU*(i+1)/8)
		var a := d*(1.+.16*sin(i*5.))+Vector3.UP*.16*cos(i*3.)
		var b := e*(1.+.16*sin(((i+1)%8)*5.))+Vector3.UP*.16*cos(((i+1)%8)*3.)
		var c := a*.68+Vector3.UP*.71
		var f := b*.68+Vector3.UP*.71
		for v in [a,b,c,c,b,f,c,f,Vector3.UP,b,a,Vector3.DOWN]:
			point(center+v*size,tint.lerp(Color("042f26"),clampf(.36-v.y*.4,0.,1.)),.065,1.)

func grass_clump() -> void:
	for i in 16:
		var dir := Vector3.RIGHT.rotated(Vector3.UP,2.4*i)
		var base := dir*(.05+.025*i)
		var width := dir.cross(Vector3.UP)*.055
		point(base-width,Color("415124"),0.,1.)
		point(base+width,Color("415124"),0.,1.)
		var tip := base+dir*(.12+.019*i)+Vector3.UP*(.62+.24*cos(i*4.))
		point(tip,Color("b2bd51"),.085,1.)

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
			stem(Vector3.ZERO,Vector3(0,4.6,0),.43,.21)
			for i in 5:
				var d := Vector3.RIGHT.rotated(Vector3.UP,i*2.4)
				var top := d*(1.6 if i<4 else .2)+Vector3.UP*(3.8+i*.58)
				crown(top,Vector3(2.5,1.93,2.21),Color("387b38").lerp(Color("81ac3a"),i*.16))
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://leaves.gdshader")
	st.set_material(mat)
	st.generate_normals()
	return st.commit()
