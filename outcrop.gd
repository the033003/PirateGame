extends RefCounted

# Three offset prisms with a common bedding direction. Their buried feet
# overlap the slope while the uneven shoulders break up the cliff outline.
static func create() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for block in 3:
		var center := Vector3((block-1)*.84,0,.28*sin(block*4.))
		var height: float = [.64,1.,.77][block]
		var rings: Array[Vector3] = []
		for row in 3:
			for i in 7:
				var d := Vector3.RIGHT.rotated(Vector3.UP,TAU*i/7+.26*block)
				var radius := .9+.13*cos(i*5.+block)-.11*row
				var p := center+d*Vector3(.86,1,1.26)*radius
				p.y = (-1.35 if row==0 else height-(.19 if row==1 else 0.))+.11*p.x+.06*sin(i*3.+block)
				p.x+=p.y*.16
				rings.append(p)
		for i in 7:
			var j := (i+1)%7
			for row in 2:
				var a := i+row*7
				var b := j+row*7
				for k in [a,b,a+7,b,b+7,a+7]:
					st.add_vertex(rings[k])
			for v in [rings[i+14],rings[j+14],center+Vector3.UP*height]:
				st.add_vertex(v)
	st.generate_normals()
	return st.commit()
