extends Node3D
# Lightweight remote silhouette. Locomotion lives on the capsule parent.
var limbs: Array[Node3D] = []
var phase := 0.

func piece(parent: Node3D, pos: Vector3, size: Vector3, color: Color, tilt := 0.) -> void:
	var mesh := CylinderMesh.new()
	mesh.radial_segments=9
	mesh.rings=1
	mesh.top_radius=.5
	mesh.bottom_radius=.46
	mesh.height=1.
	var item := MeshInstance3D.new()
	item.mesh=mesh
	item.scale=size
	item.position=pos
	item.rotation.z=tilt
	var mat := StandardMaterial3D.new()
	mat.albedo_color=color
	item.material_override=mat
	parent.add_child(item)

func _ready() -> void:
	var cloth := Color("eee1bb")
	var leather := Color("462d23")
	var skin := Color("b57450")
	var palette := [Color("ae3026"),Color("176b72"),Color("965127"),Color("583d7b")]
	var sash: Color = palette[posmod(str(get_parent().name).to_int(),4)]
	var gold := Color("dcb558")
	var hair := Color("43251c")
	piece(self,Vector3(0,1.12,0),Vector3(.51,.63,.36),cloth)
	piece(self,Vector3(0,.89,0),Vector3(.55,.14,.38),sash)
	piece(self,Vector3(0,.932,0),Vector3(.56,.067,.395),leather)
	piece(self,Vector3(0,.932,-.199),Vector3(.11,.071,.027),gold)
	piece(self,Vector3(0,1.165,-.178),Vector3(.071,.57,.046),leather,-.62)
	piece(self,Vector3(.055,1.248,-.207),Vector3(.089,.093,.029),gold,-.62)
	piece(self,Vector3(0,1.54,0),Vector3(.33,.34,.33),skin)
	piece(self,Vector3(0,1.436,-.065),Vector3(.315,.165,.29),hair)
	piece(self,Vector3(0,1.398,-.106),Vector3(.22,.132,.22),hair)
	piece(self,Vector3(0,1.55,-.173),Vector3(.074,.09,.067),skin)
	piece(self,Vector3(0,1.65,0),Vector3(.37,.11,.37),sash)
	piece(self,Vector3(0,1.72,0),Vector3(.64,.052,.58),leather)
	piece(self,Vector3(0,1.8,0),Vector3(.4,.16,.39),leather)
	for side in [-1.,1.]:
		piece(self,Vector3(side*.067,1.583,-.153),Vector3(.035,.041,.028),hair)
		piece(self,Vector3(side*.17,1.48,.039),Vector3(.088,.31,.2),hair)
		piece(self,Vector3(side*.188,1.497,-.043),Vector3(.043,.078,.048),gold)
		piece(self,Vector3(side*.105,1.336,-.141),Vector3(.16,.08,.107),cloth,side*.48)
		var hip := Node3D.new()
		hip.position=Vector3(side*.13,.87,0)
		add_child(hip)
		piece(hip,Vector3(0,-.22,0),Vector3(.24,.46,.26),Color("243342"))
		piece(hip,Vector3(0,-.62,-.02),Vector3(.21,.45,.26),leather)
		piece(hip,Vector3(0,-.438,0),Vector3(.273,.09,.273),leather)
		piece(hip,Vector3(0,-.792,-.06),Vector3(.229,.152,.365),leather)
		var shoulder := Node3D.new()
		shoulder.position=Vector3(side*.315,1.33,0)
		add_child(shoulder)
		piece(shoulder,Vector3(0,-.12,0),Vector3(.17,.34,.19),cloth)
		piece(shoulder,Vector3(0,-.44,0),Vector3(.13,.32,.15),skin)
		piece(shoulder,Vector3(0,-.48,0),Vector3(.155,.09,.17),leather)
		piece(shoulder,Vector3(0,-.27,0),Vector3(.196,.066,.2),sash)
		limbs.append(hip)
		limbs.append(shoulder)

func _process(dt: float) -> void:
	var pawn := get_parent() as CharacterBody3D
	var speed := Vector2(pawn.velocity.x,pawn.velocity.z).length()
	phase+=dt*speed*2.15
	var swing := sin(phase)*minf(.58,speed*.095)
	for i in limbs.size():
		limbs[i].rotation.x=swing*(1. if i==0 or i==3 else -1.)
