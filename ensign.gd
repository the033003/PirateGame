extends RefCounted

static var ink: Texture2D

static func print_texture() -> Texture2D:
	if ink:
		return ink
	var image := Image.new()
	image.load_svg_from_string("""<svg xmlns="http://www.w3.org/2000/svg" width="960" height="540" viewBox="0 0 480 270">
	<rect width="480" height="270" fill="#301627"/>
	<rect x="8" y="8" width="464" height="254" stroke="#ffc45e" stroke-width="5" fill="none"/>
	<path stroke="#fff2ca" stroke-width="15" fill="none" d="M32 71V190H76 M91 197V75L116 147L141 75V197 M158 197L181 73H188L211 197 M166 156H203 M229 99Q229 72 250 72T271 99V167Q271 195 250 195T229 167Z M297 66V157M297 177V197"/>
	<circle cx="389" cy="135" r="69" fill="#ffbd15"/>
	<path d="M342 117L360 103L374 116 M404 116L418 103L436 117" fill="none" stroke="#51250e" stroke-width="8" stroke-linecap="round"/>
	<path d="M343 132Q389 141 435 132C426 215 352 215 343 132" fill="#4a1c20"/>
	<path d="M347 134Q389 142 431 134L426 149Q389 159 352 149" fill="white"/>
	<path d="M366 181Q389 163 412 181Q389 200 366 181" fill="#ff6964"/>
	<path d="M345 119C333 126 301 151 320 163S346 138 345 119 M433 119C445 126 477 151 458 163S432 138 433 119" fill="#32baff" stroke="#dcfbff" stroke-width="3"/>
	</svg>""")
	image.generate_mipmaps()
	ink = ImageTexture.create_from_image(image)
	return ink

static func cloth() -> PlaneMesh:
	var mesh := PlaneMesh.new()
	mesh.orientation = PlaneMesh.FACE_Z
	mesh.size = Vector2(3.2,1.8)
	mesh.subdivide_width = 30
	mesh.subdivide_depth = 6
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = """
shader_type spatial;
render_mode cull_disabled;
uniform sampler2D ink : source_color, filter_linear_mipmap;
void vertex(){
	float wave = UV.x*9.0 - TIME*5.0 + UV.y;
	VERTEX.z += UV.x*(0.26*sin(wave)+0.09*sin(wave*2.2));
	VERTEX.y += UV.x*0.11*cos(wave);
}
void fragment(){
	ALBEDO = texture(ink,vec2(FRONT_FACING ? UV.x : 1.0-UV.x,UV.y)).rgb;
	if(!FRONT_FACING) NORMAL = -NORMAL;
}"""
	mat.set_shader_parameter("ink",print_texture())
	mesh.material = mat
	return mesh

static func hoist(mast: Node3D, size: float) -> bool:
	if mast.has_node("Ensign"):
		return false
	var flag := MeshInstance3D.new()
	flag.name = "Ensign"
	flag.mesh = cloth()
	flag.rotation.y = -PI*.5
	flag.position = Vector3(0,9.91,1.6)*size
	flag.scale = Vector3.ONE*size
	mast.add_child(flag)
	var staff := MeshInstance3D.new()
	var pole := CylinderMesh.new()
	pole.height = 2.2
	pole.top_radius = .046
	pole.bottom_radius = .066
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("61391f")
	pole.material = material
	staff.mesh = pole
	staff.position = Vector3(-1.6,0,0)
	flag.add_child(staff)
	return true
