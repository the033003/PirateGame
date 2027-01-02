extends Control

signal close_requested
signal transfer(source: int, target: int, bundle_id: int)

const COLUMNS := 6
const ROWS := 4
const PACK := COLUMNS*ROWS
const BAR := 6
const BUNDLE := PACK+BAR
const DROP := -1
const PITCH := 110
const GRID := Vector2(95,120)
const PAPER := Vector2(840,660)
const INK := Color("392519")
const RED := Color("943820")
const BOTTLE := {
	"name":"Message in a bottle", "description":"LMAO! You are lost!",
	"use":"read", "info":"A corked glass bottle containing a rolled note."
}
const ACTIONS := ["Equip","Use","Drop","Info"]
const TABS := ["CRAFT","MAP","QUESTS"]
const COLORS := [Color("ad382c"),Color("366c47"),Color("e7b63c")]

var items: Array[Dictionary] = []
var hotbar: Array[Dictionary] = []
var selected := 0
var bundle_id := 0
var cargo := {}
var nearby := 0
var hovered := -1
var dragging := -1
var context := -1
var menu_pos := Vector2.ZERO
var heading := ""
var message := ""
var pointer := Vector2.ZERO
var title := SystemFont.new()
var script_font := SystemFont.new()
var rng := RandomNumberGenerator.new()
var hud := Control.new()
var extension := [0.,0.,0.]

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	hide()
	title.font_names = PackedStringArray(["Palatino Linotype","Georgia","serif"])
	title.font_weight = 700
	script_font.font_names = PackedStringArray(["Ink Free","Georgia","serif"])
	hud.mouse_filter = MOUSE_FILTER_IGNORE
	hud.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	hud.draw.connect(func():
		if not visible: draw_hotbar())
	reset()

func reset() -> void:
	items.clear()
	hotbar.clear()
	for i in PACK:
		items.append({})
	for i in BAR:
		hotbar.append({})
	items[0] = BOTTLE
	selected = 0
	nearby = 0
	dismiss()

func dismiss() -> void:
	dragging = -1
	hovered = -1
	context = -1
	message = ""
	bundle_id = 0
	cargo = {}
	extension.fill(0.)
	mouse_default_cursor_shape = CURSOR_ARROW
	hide()
	hud.queue_redraw()

func origin() -> Vector2:
	return ((size-PAPER)*.5).round()-Vector2(0,45)

func slot(index: int) -> Rect2:
	if index==BUNDLE:
		return Rect2(origin()+Vector2(-176,285),Vector2.ONE*100)
	if index>=PACK:
		return Rect2(Vector2(size.x*.5-BAR*45+5+(index-PACK)*90,size.y-102),Vector2.ONE*80)
	return Rect2(origin()+GRID+Vector2(index%COLUMNS,floori(float(index)/COLUMNS))*PITCH,Vector2.ONE*100)

func item_at(index: int) -> Dictionary:
	if index==BUNDLE:
		return cargo
	return hotbar[index-PACK] if index>=PACK else items[index]

func select_slot(index: int) -> void:
	selected = posmod(index,BAR)
	hud.queue_redraw()

func show_text(label: String, text: String) -> void:
	heading = label
	message = text
	context = -1
	dragging = -1
	queue_redraw()

func back() -> void:
	if not message.is_empty() or context>=0:
		message = ""
		context = -1
		queue_redraw()
	else:
		close_requested.emit()

func action(which: int) -> void:
	var source := context
	context = -1
	var item := item_at(source)
	if item.is_empty():
		return
	match ACTIONS[which]:
		"Equip":
			if source>=PACK and source<BUNDLE:
				select_slot(source-PACK)
			else:
				transfer.emit(source,PACK+selected,bundle_id)
		"Use":
			match item.get("use",""):
				"read": show_text("A note from the sea",item.description)
				_: show_text(item.name,"This item cannot be used.")
		"Drop":
			if source==BUNDLE:
				show_text("Bundle","Already on the ground.")
			else:
				transfer.emit(source,DROP,bundle_id)
		"Info":
			show_text(item.name,item.get("info",item.description))

func menu_row(i: int) -> Rect2:
	return Rect2(menu_pos+Vector2(0,i*44),Vector2(164,44))

func ribbon(i: int) -> Rect2:
	return Rect2(origin()+Vector2(PAPER.x-8,135+i*90),Vector2(144+extension[i],60))

func _process(dt: float) -> void:
	if not visible:
		return
	for i in TABS.size():
		var active := ribbon(i).has_point(pointer) and context<0 and message.is_empty()
		var next := move_toward(extension[i],30. if active else 0.,dt*235.)
		if next!=extension[i]:
			extension[i] = next
			queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if not event is InputEventMouse:
		return
	pointer = event.position
	var click: bool = event is InputEventMouseButton and event.pressed
	if not message.is_empty():
		if click:
			back()
		return
	if context>=0:
		if click:
			for i in ACTIONS.size():
				if menu_row(i).has_point(pointer):
					action(i)
					break
			context = -1
		queue_redraw()
		return
	var over_close := pointer.distance_to(origin()+Vector2(770,94))<23.
	var previous := hovered
	hovered = -1
	for i in range(BUNDLE+int(bundle_id!=0)):
		if slot(i).has_point(pointer):
			hovered = i
			break
	var occupied := hovered>=0 and not item_at(hovered).is_empty()
	if click and event.button_index==MOUSE_BUTTON_RIGHT and occupied:
		dragging = -1
		context = hovered
		menu_pos = pointer.min(size-Vector2(178,190))
	elif event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if event.pressed:
			if over_close:
				close_requested.emit()
				return
			if occupied:
				dragging = hovered
		elif dragging>=0:
			if hovered>=0 and hovered!=dragging:
				transfer.emit(dragging,hovered,bundle_id)
			dragging = -1
	mouse_default_cursor_shape = CURSOR_POINTING_HAND if over_close or occupied else CURSOR_ARROW
	if dragging>=0:
		mouse_default_cursor_shape = CURSOR_DRAG
	if previous!=hovered or dragging>=0 or event is InputEventMouseButton:
		queue_redraw()

func _notification(what: int) -> void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT:
		dragging = -1
		hovered = -1
		context = -1
		queue_redraw()
		hud.queue_redraw()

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

func bottle(center: Vector2, canvas: Control, scale_factor := 1.) -> void:
	canvas.draw_set_transform(center,-.56,Vector2.ONE*scale_factor)
	var glass := PackedVector2Array([Vector2(-10,-31),Vector2(-9,-16),Vector2(-19,-9),
		Vector2(-21,0),Vector2(-21,34),Vector2(-16,39),Vector2(16,39),Vector2(21,34),
		Vector2(21,0),Vector2(19,-9),Vector2(9,-16),Vector2(10,-31),Vector2(-10,-31)])
	canvas.draw_rect(Rect2(-9,-44,18,14),Color("ae632b"))
	canvas.draw_rect(Rect2(-9,-44,18,14),INK,false,2)
	canvas.draw_colored_polygon(glass,Color("377970"))
	canvas.draw_polyline(glass,INK,3,true)
	canvas.draw_rect(Rect2(-13,-34,26,7),Color("76ad95"))
	canvas.draw_rect(Rect2(-13,-34,26,7),INK,false,2)
	canvas.draw_rect(Rect2(-11,-6,21,38),Color("ffe1a0"))
	canvas.draw_rect(Rect2(-11,-6,21,38),INK,false,2)
	canvas.draw_line(Vector2(-6,-6),Vector2(-6,31),Color("a6743c"),2)
	canvas.draw_line(Vector2(-12,13),Vector2(11,13),RED,4)
	canvas.draw_circle(Vector2(2,13),5,RED)
	canvas.draw_polyline(PackedVector2Array([Vector2(-15,21),Vector2(-15,-3),Vector2(-6,-13)]),Color("e3fff0bb"),3,true)
	canvas.draw_line(Vector2(-14,34),Vector2(13,34),Color("173f38"),3)
	canvas.draw_set_transform(Vector2.ZERO)


func draw_hotbar() -> void:
	var canvas: Control = self if visible else hud
	for i in BAR:
		var box := slot(PACK+i)
		if selected==i:
			for j in range(1,11):
				canvas.draw_rect(box.grow(j),Color(1.,.74,.16,.46-j*.04),false,2.)
		canvas.draw_rect(box,Color("f9dfa7") if selected==i or hovered==PACK+i else Color("372519ed"))
		canvas.draw_rect(box,Color("ffdd73") if selected==i else Color("c49d65"),false,3)
		canvas.draw_rect(box.grow(-6),Color("966838"),false,1)
		if not hotbar[i].is_empty() and dragging!=PACK+i:
			bottle(box.get_center(),canvas,.76)
		canvas.draw_string(title,box.position+Vector2(8,20),str(i+1),HORIZONTAL_ALIGNMENT_LEFT,-1,16,INK if selected==i or hovered==PACK+i else Color("ffe4aa"))
	if nearby and not visible:
		var prompt := Rect2(Vector2(size.x*.5-124,size.y-168),Vector2(248,46))
		hud.draw_rect(prompt,Color("291b11eb"))
		hud.draw_string(title,prompt.position+Vector2(0,31),"[E]   Open bundle",HORIZONTAL_ALIGNMENT_CENTER,248,23,Color("ffe1a5"))

func _draw() -> void:
	rng.seed = 418
	var o := origin()
	draw_rect(Rect2(Vector2.ZERO,size),Color("08191bb0"))
	for i in TABS.size():
		var r := ribbon(i)
		var a := r.position
		var b := r.end
		var outline := PackedVector2Array([a,Vector2(b.x,a.y),b-Vector2(18,30),b,Vector2(a.x,b.y),a])
		draw_colored_polygon(outline,COLORS[i].lightened(extension[i]/135.))
		draw_polyline(outline,INK,2,true)
		for y in [6,54]:
			draw_dashed_line(a+Vector2(5,y),Vector2(b.x-10,a.y+y),Color("fff4c599"),1.5,5)
		draw_string(title,a+Vector2(0,38),TABS[i],HORIZONTAL_ALIGNMENT_CENTER,r.size.x-10,22,INK if i==2 else Color("fff0cb"))
	parchment(o)
	if bundle_id:
		var panel := slot(BUNDLE).grow_individual(38,64,38,30)
		draw_rect(panel,Color("e5c183"))
		frame(panel.grow(-6),INK,2)
		draw_string(title,panel.position+Vector2(0,42),"BUNDLE",HORIZONTAL_ALIGNMENT_CENTER,176,24,INK)
	for i in range(BUNDLE+int(bundle_id!=0)):
		if i>=PACK and i<BUNDLE:
			continue
		var box := slot(i)
		draw_rect(box,Color("fff3b8ce") if i==hovered else Color("68350813"))
		frame(box,RED if i==hovered else INK,3.5 if i==hovered else 2.4)
		frame(box.grow(-4),Color("55351966"),1)
		if i!=dragging and not item_at(i).is_empty():
			bottle(box.get_center(),self)
	draw_hotbar()
	var item := item_at(hovered) if hovered>=0 and dragging<0 else {}
	if item.is_empty():
		draw_string(script_font,o+Vector2(0,602),"Drag to move   ·   Right-click for actions   ·   Tab to close",HORIZONTAL_ALIGNMENT_CENTER,840,24,INK)
	else:
		draw_string(title,o+Vector2(0,584),item.name,HORIZONTAL_ALIGNMENT_CENTER,840,23,RED)
		draw_string(script_font,o+Vector2(0,614),item.description,HORIZONTAL_ALIGNMENT_CENTER,840,26,INK)
	if dragging>=0:
		bottle(pointer,self)
	if context>=0:
		for i in ACTIONS.size():
			var row := menu_row(i)
			draw_rect(row,RED if row.has_point(pointer) else INK)
			draw_rect(row,Color("bc935d"),false,1)
			draw_string(title,row.position+Vector2(19,30),ACTIONS[i],HORIZONTAL_ALIGNMENT_LEFT,-1,23,Color("ffe7b5"))
	if not message.is_empty():
		draw_rect(Rect2(Vector2.ZERO,size),Color("160e0899"))
		var card := Rect2(size*.5-Vector2(340,132),Vector2(680,264))
		draw_rect(card,Color("f5dcaa"))
		frame(card.grow(-10),INK,2)
		draw_string(title,card.position+Vector2(0,69),heading,HORIZONTAL_ALIGNMENT_CENTER,680,32,RED)
		draw_string(script_font,card.position+Vector2(0,144),message,HORIZONTAL_ALIGNMENT_CENTER,680,34 if message.length()<30 else 24,INK)
		draw_string(title,card.position+Vector2(0,222),"Click to return",HORIZONTAL_ALIGNMENT_CENTER,680,19,RED)
