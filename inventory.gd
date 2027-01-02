extends Control

signal close_requested

const COLUMNS := 6
const ROWS := 4
const PITCH := 110
const GRID := Vector2(95,120)
const PAPER := Vector2(840,660)
const INK := Color("392519")
const RED := Color("943820")
const BOTTLE := {"name":"Message in a bottle", "description":"LAMO! You are lost!"}

var items: Array[Dictionary] = []
var hovered := -1
var dragging := -1
var pointer := Vector2.ZERO
var title := SystemFont.new()
var script_font := SystemFont.new()
var rng := RandomNumberGenerator.new()

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	hide()
	title.font_names = PackedStringArray(["Palatino Linotype","Georgia","serif"])
	title.font_weight = 700
	script_font.font_names = PackedStringArray(["Ink Free","Georgia","serif"])
	for i in COLUMNS*ROWS:
		items.append({})
	items[0] = BOTTLE

func dismiss() -> void:
	dragging = -1
	hovered = -1
	mouse_default_cursor_shape = CURSOR_ARROW
	hide()

func origin() -> Vector2:
	return ((size-PAPER)*.5).round()

func slot(index: int) -> Rect2:
	return Rect2(origin()+GRID+Vector2(index%COLUMNS,floori(float(index)/COLUMNS))*PITCH,Vector2.ONE*100)

func _gui_input(event: InputEvent) -> void:
	if not event is InputEventMouse:
		return
	pointer = event.position
	var over_close := pointer.distance_to(origin()+Vector2(770,94))<23.
	var previous := hovered
	hovered = -1
	for i in items.size():
		if slot(i).has_point(pointer):
			hovered = i
			break
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if event.pressed:
			if over_close:
				close_requested.emit()
				return
			if hovered>=0 and not items[hovered].is_empty():
				dragging = hovered
		elif dragging>=0:
			if hovered>=0:
				var other := items[hovered]
				items[hovered] = items[dragging]
				items[dragging] = other
			dragging = -1
		queue_redraw()
	if previous!=hovered or dragging>=0:
		queue_redraw()
	var clickable := over_close or (hovered>=0 and not items[hovered].is_empty())
	mouse_default_cursor_shape = CURSOR_POINTING_HAND if clickable else CURSOR_ARROW
	if dragging>=0:
		mouse_default_cursor_shape = CURSOR_DRAG

func _notification(what: int) -> void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT:
		dragging = -1
		hovered = -1
		queue_redraw()

# Use a repeatable pen stroke so the ink stays still while dragging.
func stroke(a: Vector2,b: Vector2,color: Color,width: float,roughness := .9) -> void:
	var line := PackedVector2Array([a])
	var normal := (b-a).normalized().orthogonal()
	var count := ceili(a.distance_to(b)/8.)
	for j in range(1,count):
		line.append(a.lerp(b,float(j)/count)+normal*rng.randf_range(-roughness,roughness))
	line.append(b)
	draw_polyline(line,color,width,true)

func frame(box: Rect2,color: Color,width: float) -> void:
	var a := box.position
	var b := box.end
	stroke(a-Vector2(3,0),Vector2(b.x+2,a.y),color,width)
	stroke(Vector2(b.x,a.y-2),b+Vector2(0,3),color,width)
	stroke(b+Vector2(2,0),Vector2(a.x-2,b.y),color,width)
	stroke(Vector2(a.x,b.y+2),a-Vector2(0,3),color,width)

func parchment(o: Vector2) -> void:
	var border := PackedVector2Array()
	var corners := [o,o+Vector2(PAPER.x,0),o+PAPER,o+Vector2(0,PAPER.y)]
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i+1)%4]
		for j in 80:
			var tear := rng.randf_range(-3,3)
			if j>2 and j<77 and rng.randf()<.05:
				tear = -rng.randf_range(6,14)
			border.append(a.lerp(b,j/80.)+(b-a).normalized().orthogonal()*tear)
	draw_set_transform(Vector2(6,12))
	draw_colored_polygon(border,Color("120b0788"))
	draw_set_transform(Vector2.ZERO)
	draw_colored_polygon(border,Color("ebce91"))
	border.append(border[0])
	draw_polyline(border,Color("784214"),3,true)
	for j in 17:
		draw_rect(Rect2(o,PAPER).grow(-j*2.-3),Color("7d41100c"),false,3)
	for j in 1900:
		var p := o+Vector2(rng.randf_range(8,832),rng.randf_range(8,652))
		draw_circle(p,rng.randf_range(.4,2),Color("652f111b"))
	for j in 90:
		var p := o+Vector2(rng.randf_range(36,804),rng.randf_range(36,624))
		draw_circle(p,rng.randf_range(8,35),Color("8f4b1109"))
	frame(Rect2(o,PAPER).grow(-29),Color("74431f"),2)
	frame(Rect2(o,PAPER).grow(-34),Color("74431f99"),1)
	# Compass rose and a dotted course ending in a red cross.
	var c := o+Vector2(126,77)
	for r in [23,29]:
		draw_arc(c,r,0,TAU,64,INK,1.4,true)
	for i in 8:
		var d := Vector2.UP.rotated(i*PI/4)
		var tip := c+d*(36 if i%2==0 else 19)
		var side := d.orthogonal()*5
		draw_colored_polygon(PackedVector2Array([c,tip,c+side]),RED if i==0 else INK)
		draw_polyline(PackedVector2Array([c,tip,c-side,c]),INK,1.2,true)
	for i in 49:
		var p := o+Vector2(55+i*15,78+sin(i*.42)*16)
		if i>7 and (p.x<o.x+263 or p.x>o.x+577) and i%2==0:
			draw_line(p,p+Vector2(12,cos(i*.42)*5),INK,2,true)
	var x := o+Vector2(770,94)
	for s in [-1,1]:
		stroke(x-Vector2(12,12*s),x+Vector2(12,12*s),RED,5)
	draw_string(title,o+Vector2(0,93),"INVENTORY",HORIZONTAL_ALIGNMENT_CENTER,840,45,INK)

func bottle(center: Vector2) -> void:
	draw_set_transform(center,-.56)
	var glass := PackedVector2Array([Vector2(-10,-31),Vector2(-9,-16),Vector2(-19,-9),
		Vector2(-21,0),Vector2(-21,34),Vector2(-16,39),Vector2(16,39),Vector2(21,34),
		Vector2(21,0),Vector2(19,-9),Vector2(9,-16),Vector2(10,-31),Vector2(-10,-31)])
	draw_rect(Rect2(-9,-44,18,14),Color("ae632b"))
	draw_rect(Rect2(-9,-44,18,14),INK,false,2)
	draw_colored_polygon(glass,Color("377970"))
	draw_polyline(glass,INK,3,true)
	draw_rect(Rect2(-13,-34,26,7),Color("76ad95"))
	draw_rect(Rect2(-13,-34,26,7),INK,false,2)
	draw_rect(Rect2(-11,-6,21,38),Color("ffe1a0"))
	draw_rect(Rect2(-11,-6,21,38),INK,false,2)
	draw_line(Vector2(-6,-6),Vector2(-6,31),Color("a6743c"),2)
	draw_line(Vector2(-12,13),Vector2(11,13),RED,4)
	draw_circle(Vector2(2,13),5,RED)
	draw_polyline(PackedVector2Array([Vector2(-15,21),Vector2(-15,-3),Vector2(-6,-13)]),Color("e3fff0bb"),3,true)
	draw_line(Vector2(-14,34),Vector2(13,34),Color("173f38"),3)
	draw_set_transform(Vector2.ZERO)

func _draw() -> void:
	rng.seed = 418
	var o := origin()
	draw_rect(Rect2(Vector2.ZERO,size),Color("08191bb0"))
	parchment(o)
	for i in items.size():
		var box := slot(i)
		draw_rect(box,Color("fff3b8ce") if i==hovered else Color("68350813"))
		frame(box,RED if i==hovered else INK,3.5 if i==hovered else 2.4)
		frame(box.grow(-4),Color("55351966"),1)
		if i!=dragging and not items[i].is_empty():
			bottle(box.get_center())
	if dragging>=0:
		bottle(pointer)
	var item := items[hovered] if hovered>=0 and dragging<0 else {}
	if item.is_empty():
		draw_string(script_font,o+Vector2(0,602),"Drag to move     ·     Tab to close",HORIZONTAL_ALIGNMENT_CENTER,840,26,INK)
	else:
		draw_string(title,o+Vector2(0,584),item.name,HORIZONTAL_ALIGNMENT_CENTER,840,23,RED)
		draw_string(script_font,o+Vector2(0,614),item.description,HORIZONTAL_ALIGNMENT_CENTER,840,26,INK)
