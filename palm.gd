extends RefCounted

static func create() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(1,7,0)
	for i in 6:
		var a := Vector3.RIGHT.rotated(Vector3.UP,TAU*i/6)
		var b := Vector3.RIGHT.rotated(Vector3.UP,TAU*(i+1)/6)
		st.set_color(Color("795034").lightened(0.025*i))
		for v in [a*.27,b*.27,top+a*.13,top+a*.13,b*.27,top+b*.13]:
			st.add_vertex(v)
	for i in 13:
		var d := Vector3.RIGHT.rotated(Vector3.UP,i*2.4)
		var side := d.cross(Vector3.UP)
		var a := top
		var w := Vector3.ZERO
		st.set_color(Color("286035").lerp(Color("96bb38"),float(i%5)/5))
		for j in range(1,6):
			var t := j*.2
			var b := top+d*t*(3.6-i*.09)+Vector3.UP*(t*(3.5+i*.23)-5*t*t)
			var u := side*sin(PI*t)*.52
			for v in [a-w,a+w,b-u,b-u,a+w,b+u]:
				st.add_vertex(v)
			a=b
			w=u
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	st.set_material(mat)
	st.generate_normals()
	return st.commit()
