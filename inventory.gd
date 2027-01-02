extends Control

signal build_requested(kind: int)
signal close_requested

const Ship = preload("res://ship.gd")
const BUILD := 3
const MAP := 1
const PACK_TAB := 4
var page := PACK_TAB
var return_page := -1
var world: Node
var chart := preload("res://chart.gd").new()
var held := 0
var just_picked := false
signal portion(source: int,target: int,count: int)
var can_build := true
var round_hull := false
var illustrations := {}

signal transfer(source: int, target: int)
signal sort_requested

const COLUMNS := 6
const ROWS := 4
const PACK := COLUMNS*ROWS
const BAR := 6
const TOTAL := PACK+BAR
const TAKE := -2
const SORT := -3
const ROCK := {"name":"Rock","description":"A smooth stone for crafting.","category":"Crafting","stack":true}
const STICK := {"name":"Stick","description":"A dry branch for crafting.","category":"Crafting","stack":true}
const DROP := -1
const PITCH := 110
const GRID := Vector2(95,120)
const PAPER := Vector2(840,660)
const INK := Color("392519")
const RED := Color("943820")
const BOTTLE := {
	"name":"Message in a bottle", "description":"LMAO! You are lost!",
	"category":"Valuable", "use":"read", "info":"A corked glass bottle containing a rolled note."
}
const CRAFT := 0
const MAKE := -4
const HARVEST := -5
const WOOD := {"name":"Wood","category":"Crafting","stack":true,"description":"Timber cut from an island tree."}
const ORE := {"name":"Ore","category":"Crafting","stack":true,"description":"Raw metal from a golden vein."}
const TOOLS := [
	{"name":"Pickaxe","category":"Tool","description":"Break boulders and mine ore."},
	{"name":"Shovel","category":"Tool","description":"Digging is not available yet."},
	{"name":"Axe","category":"Tool","description":"Fell trees for wood and sticks."},
	{"name":"Flag","category":"Flag","description":"Click a mast to fly LMAO!"}
]
const TOOL_COST := {"Rock":5,"Stick":5}
const FLAG_COST := {"Message in a bottle":1,"Stick":2}
signal craft(index: int)
const ACTIONS := ["Equip","Use","Drop","Info"]
const TABS := ["CRAFT","MAP","QUESTS","BUILD","INVENTORY"]
const COLORS := [Color("ad382c"),Color("366c47"),Color("e7b63c"),Color("195560"),Color("764127")]

var items: Array[Dictionary] = []
var hotbar: Array[Dictionary] = []
var selected := 0
var nearby := ""
var show_collect := false
var notices: Array[Dictionary] = []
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
var extension := [0.,0.,0.,0.,0.]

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
	chart.reset()
	return_page = -1
	page = PACK_TAB
	items.clear()
	hotbar.clear()
	for i in PACK:
		items.append({})
	for i in BAR:
		hotbar.append({})
	items[0] = BOTTLE
	selected = 0
	nearby = ""
	show_collect = false
	notices.clear()
	dismiss()

func quick_map() -> void:
	if return_page<0:
		return_page = page
	page = MAP
	cancel_hold()
	context = -1
	message = ""
	hovered = -1
	queue_redraw()

func dismiss() -> void:
	if return_page>=0:
		page = return_page
		return_page = -1
	chart.close_menu()
	chart.panning = false
	cancel_hold()
	hovered = -1
	context = -1
	message = ""
	extension.fill(0.)
	mouse_default_cursor_shape = CURSOR_ARROW
	hide()
	hud.queue_redraw()

func origin() -> Vector2:
	return ((size-PAPER)*.5).round()-Vector2(0,45)

func slot(index: int) -> Rect2:
	if index>=PACK:
		return Rect2(Vector2(size.x*.5-BAR*45+5+(index-PACK)*90,size.y-102),Vector2.ONE*80)
	return Rect2(origin()+GRID+Vector2(index%COLUMNS,floori(float(index)/COLUMNS))*PITCH,Vector2.ONE*100)

func item_at(index: int) -> Dictionary:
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
	if chart.menu_open:
		chart.close_menu()
		queue_redraw()
	elif not message.is_empty() or context>=0:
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
			if source>=PACK:
				select_slot(source-PACK)
			else:
				transfer.emit(source,PACK+selected)
		"Use":
			match item.get("use",""):
				"read": show_text("A note from the sea",item.description)
				_: show_text(item.name,"This item cannot be used.")
		"Drop":
			transfer.emit(source,DROP)
		"Info":
			show_text(item.name,item.get("info",item.description))

func menu_row(i: int) -> Rect2:
	return Rect2(menu_pos+Vector2(0,i*44),Vector2(164,44))

func ribbon(i: int) -> Rect2:
	return Rect2(origin()+Vector2(PAPER.x-8,91+((i+1)%5)*98),Vector2(169+extension[i],60))

func sort_box() -> Rect2:
	return Rect2(origin()+Vector2(601,55),Vector2(104,43))

func notify_player(text: String) -> void:
	notices.push_front({"text":text,"time":2.4})
	if notices.size()>4:
		notices.pop_back()
	hud.queue_redraw()

func _process(dt: float) -> void:
	if world and world.spawned:
		chart.explore(world)
		if visible and page==MAP and chart.refresh(dt):
			queue_redraw()
	if not notices.is_empty():
		for notice in notices:
			notice.time-=dt
		while not notices.is_empty() and notices.back().time<=0.:
			notices.pop_back()
			if visible and page==CRAFT:
				queue_redraw()
		hud.queue_redraw()
	if not visible:
		return
	for i in TABS.size():
		var active := i==page or ribbon(i).has_point(pointer) and context<0 and message.is_empty()
		var next := move_toward(extension[i],30. if active else 0.,dt*235.)
		if next!=extension[i]:
			extension[i] = next
			queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if not event is InputEventMouse:
		return
	var was_over_sort := sort_box().has_point(pointer)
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
	var over_sort := sort_box().has_point(pointer)
	var over_close := pointer.distance_to(origin()+Vector2(770,94))<23.
	var left: bool = click and event.button_index==MOUSE_BUTTON_LEFT
	if left:
		for index in [PACK_TAB,MAP,BUILD,CRAFT]:
			if ribbon(index).has_point(pointer):
				page = index
				cancel_hold()
				chart.close_menu()
				chart.panning = false
				hovered = -1
				queue_redraw()
				return
		if over_close:
			close_requested.emit()
			return
	if page==CRAFT:
		if left:
			for i in TOOLS.size():
				if recipe_box(i).has_point(pointer) and affordable(i):
					craft.emit(i)
		queue_redraw()
		return
	if page==MAP:
		chart.input(event,origin())
		mouse_default_cursor_shape = CURSOR_DRAG if chart.panning else CURSOR_ARROW
		if chart.panning or click or chart.menu_open:
			queue_redraw()
		return
	if page==BUILD:
		if left and mode_box().has_point(pointer):
			if can_build:
				round_hull = true
				close_requested.emit()
				build_requested.emit(Ship.HULL)
			accept_event()
			return
		hovered = -1
		for i in Ship.NAMES.size()+1:
			if card_rect(i).has_point(pointer):
				hovered = i
		mouse_default_cursor_shape = CURSOR_POINTING_HAND if hovered>=0 or over_close or mode_box().has_point(pointer) else CURSOR_ARROW
		queue_redraw()
		if left and hovered>=0 and can_build:
			var choice := hovered
			if choice==Ship.HULL:
				round_hull = false
			accept_event()
			close_requested.emit()
			build_requested.emit(choice)
		return
	var previous := hovered
	hovered = -1
	for i in TOTAL:
		if slot(i).has_point(pointer):
			hovered = i
			break
	var occupied := hovered>=0 and not item_at(hovered).is_empty()
	if click and event.button_index==MOUSE_BUTTON_RIGHT:
		if dragging>=0:
			just_picked = false
			place_held(true)
		elif occupied and event.shift_pressed and item_at(hovered).get("count",1)>1:
			dragging = hovered
			held = int(item_at(hovered).count)>>1
			just_picked = false
		elif occupied:
			context = hovered
			menu_pos = pointer.min(size-Vector2(178,190))
	elif event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if event.pressed:
			if over_sort:
				cancel_hold()
				sort_requested.emit()
			elif dragging>=0:
				place_held(false)
			elif occupied:
				dragging = hovered
				held = item_at(hovered).get("count",1)
				just_picked = true
		elif dragging>=0 and just_picked:
			just_picked = false
			if hovered!=dragging:
				place_held(false)
	mouse_default_cursor_shape = CURSOR_POINTING_HAND if over_sort or over_close or occupied else CURSOR_ARROW
	if dragging>=0:
		mouse_default_cursor_shape = CURSOR_DRAG
	if previous!=hovered or over_sort!=was_over_sort or dragging>=0 or event is InputEventMouseButton:
		queue_redraw()

func cancel_hold() -> void:
	dragging = -1
	held = 0
	just_picked = false

# The source remains authoritative until a placement succeeds. Closing the
# pack or changing tabs cannot lose the part still on the cursor.
func place_held(single: bool) -> void:
	var source := item_at(dragging)
	if single and hovered==dragging and held>1:
		held-=1
		return
	if source.is_empty() or hovered==dragging:
		cancel_hold()
		return
	var amount := 1 if single else held
	if hovered<0:
		if not single and outside_inventory(pointer):
			portion.emit(dragging,DROP,amount)
		if not single:
			cancel_hold()
		return
	var target := item_at(hovered)
	if not target.is_empty() and (single or amount<source.get("count",1)):
		if not source.get("stack",false) or target.name!=source.name:
			return
	portion.emit(dragging,hovered,amount)
	held-=amount
	if held<=0:
		cancel_hold()

func slot_item(i: int) -> Dictionary:
	var item := item_at(i)
	if dragging!=i:
		return item
	var remaining: int = item.get("count",1)-held
	if remaining<=0:
		return {}
	var rest := item.duplicate()
	rest.count = remaining
	return rest

func outside_inventory(point: Vector2) -> bool:
	if Rect2(origin(),PAPER).grow(5).has_point(point):
		return false
	for i in TABS.size():
		if ribbon(i).has_point(point):
			return false
	return not slot(PACK).merge(slot(TOTAL-1)).grow(5).has_point(point)

func _notification(what: int) -> void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT:
		cancel_hold()
		chart.panning = false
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
	draw_string(title,o+Vector2(0,93),"SHIPWRIGHT" if page==BUILD else TABS[page],HORIZONTAL_ALIGNMENT_CENTER,840,45,INK)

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


func icon(item: Dictionary,center: Vector2,canvas: Control,factor := 1.) -> void:
	canvas.draw_set_transform(center,0.,Vector2.ONE*factor)
	match item.name:
		"Rock","Ore":
			var shape := PackedVector2Array([Vector2(-36,10),Vector2(-23,-16),Vector2(1,-29),Vector2(28,-17),Vector2(37,11),Vector2(18,26),Vector2(-22,24),Vector2(-36,10)])
			canvas.draw_colored_polygon(shape,Color("736f67"))
			canvas.draw_colored_polygon(PackedVector2Array([shape[0],shape[1],shape[2],shape[3],Vector2(7,2)]),Color("bfb8a6"))
			canvas.draw_polyline(shape,INK,3,true)
			canvas.draw_polyline(PackedVector2Array([shape[0],Vector2(7,2),shape[5]]),Color("514a43"),2,true)
			if item.name=="Ore":
				canvas.draw_line(shape[1],shape[5],Color("ffbe39"),8,true)
		"Flag":
			canvas.draw_texture_rect(preload("res://ensign.gd").print_texture(),Rect2(-42,-25,84,50),false)
		"Pickaxe","Axe","Shovel":
			canvas.draw_line(Vector2(-26,35),Vector2(14,-20),INK,12,true)
			canvas.draw_line(Vector2(-26,35),Vector2(14,-20),Color("ad6634"),7,true)
			var head := PackedVector2Array([Vector2(-20,-36),Vector2(6,-33),Vector2(31,-14),Vector2(38,9),Vector2(21,-6),Vector2(0,-22)])
			if item.name=="Axe":
				head = PackedVector2Array([Vector2(-25,-39),Vector2(24,-21),Vector2(14,-9),Vector2(-32,-9)])
			elif item.name=="Shovel":
				head = PackedVector2Array([Vector2(-3,-25),Vector2(32,-39),Vector2(28,-5),Vector2(20,0)])
			canvas.draw_colored_polygon(head,Color("879597"))
			head.append(head[0])
			canvas.draw_polyline(head,INK,3,true)
		"Wood":
			canvas.draw_line(Vector2(-20,20),Vector2(20,-20),INK,34,true)
			canvas.draw_line(Vector2(-20,20),Vector2(20,-20),Color("854326"),29,true)
			canvas.draw_circle(Vector2(-20,20),15,Color("edbb76"))
			canvas.draw_circle(Vector2(-20,20),9,INK,false,2)
		"Stick":
			for width in [13,8]:
				var color := INK if width==13 else Color("ac6836")
				canvas.draw_line(Vector2(-30,32),Vector2(29,-33),color,width,true)
				canvas.draw_line(Vector2(-4,3),Vector2(24,0),color,width-3,true)
			canvas.draw_line(Vector2(-30,32),Vector2(-26,28),Color("ebbc76"),8,true)
		_:
			bottle(center,canvas,factor)
	canvas.draw_set_transform(Vector2.ZERO)
	if item.get("count",1)>1:
		var p := center+Vector2(25,27)*factor
		canvas.draw_rect(Rect2(p-Vector2(20,13),Vector2(40,26)),INK)
		canvas.draw_string(title,p+Vector2(-20,7),str(item.count),HORIZONTAL_ALIGNMENT_CENTER,40,19,Color("ffedbc"))

func draw_hotbar() -> void:
	var canvas: Control = self if visible else hud
	for i in BAR:
		if not visible and hotbar.all(func(item): return item.is_empty()):
			break
		var box := slot(PACK+i)
		if selected==i:
			for j in range(1,11):
				canvas.draw_rect(box.grow(j),Color(1.,.74,.16,.46-j*.04),false,2.)
		canvas.draw_rect(box,Color("f9dfa7") if selected==i or hovered==PACK+i else Color("372519ed"))
		canvas.draw_rect(box,Color("ffdd73") if selected==i else Color("c49d65"),false,3)
		canvas.draw_rect(box.grow(-6),Color("966838"),false,1)
		var shown := slot_item(PACK+i)
		if not shown.is_empty():
			icon(shown,box.get_center(),canvas,.76)
		canvas.draw_string(title,box.position+Vector2(8,20),str(i+1),HORIZONTAL_ALIGNMENT_LEFT,-1,16,INK if selected==i or hovered==PACK+i else Color("ffe4aa"))
	if not visible:
		for i in notices.size():
			var notice := notices[i]
			var alpha := minf(1.,notice.time*2.5)
			var pos := Vector2(size.x*.71,size.y*.18+i*37)
			hud.draw_string_outline(title,pos,notice.text,HORIZONTAL_ALIGNMENT_LEFT,-1,25,6,Color(0.12,.07,.02,alpha))
			hud.draw_string(title,pos,notice.text,HORIZONTAL_ALIGNMENT_LEFT,-1,25,Color(1.,.9,.63,alpha))
	if show_collect and not visible:
		var center := hud.size*.5
		hud.draw_arc(center,5.,0,TAU,24,Color("fff6df99"),1.5,true)
		var label := center+Vector2(-60,30)
		hud.draw_string_outline(title,label,"(E) Collect",HORIZONTAL_ALIGNMENT_CENTER,120,17,3,Color("19171772"))
		hud.draw_string(title,label,"(E) Collect",HORIZONTAL_ALIGNMENT_CENTER,120,17,Color("fff8e9ad"))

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
		draw_string(title,a+Vector2(0,38),TABS[i],HORIZONTAL_ALIGNMENT_CENTER,r.size.x-10,19 if i==PACK_TAB else 22,INK if i==2 else Color("fff0cb"))
	parchment(o)
	if page==CRAFT:
		draw_recipes(o)
		return
	if page==MAP:
		chart.draw(self,o,world)
		return
	if page==BUILD:
		draw_plans(o)
		return
	var button := sort_box()
	draw_rect(button,RED if button.has_point(pointer) else INK)
	frame(button.grow(-4),Color("ddb878"),1)
	draw_string(title,button.position+Vector2(0,29),"SORT",HORIZONTAL_ALIGNMENT_CENTER,button.size.x,21,Color("ffe9bb"))
	for i in PACK:
		var box := slot(i)
		draw_rect(box,Color("fff3b8ce") if i==hovered else Color("68350813"))
		frame(box,RED if i==hovered else INK,3.5 if i==hovered else 2.4)
		frame(box.grow(-4),Color("55351966"),1)
		var shown := slot_item(i)
		if not shown.is_empty():
			icon(shown,box.get_center(),self)
	draw_hotbar()
	var item := item_at(hovered) if hovered>=0 and dragging<0 else {}
	if dragging>=0:
		draw_string(script_font,o+Vector2(0,602),"Click to place   ·   Right-click to place one   ·   Drop outside",HORIZONTAL_ALIGNMENT_CENTER,840,24,INK)
	elif item.is_empty():
		draw_string(script_font,o+Vector2(0,602),"Click or drag to move   ·   Shift + right-click to halve",HORIZONTAL_ALIGNMENT_CENTER,840,24,INK)
	else:
		draw_string(title,o+Vector2(0,584),item.name+"   ·   "+item.category,HORIZONTAL_ALIGNMENT_CENTER,840,23,RED)
		draw_string(script_font,o+Vector2(0,614),item.description,HORIZONTAL_ALIGNMENT_CENTER,840,26,INK)
	if dragging>=0 and not item_at(dragging).is_empty():
		var carried := item_at(dragging).duplicate()
		carried.count = held
		icon(carried,pointer,self)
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

func mode_box() -> Rect2:
	return Rect2(origin()+Vector2(68,513),Vector2(174,48))

func card_rect(i: int) -> Rect2:
	var pos := origin()+Vector2(68,129)
	if i==Ship.NAMES.size():
		return Rect2(pos+Vector2(550,384),Vector2(154,48))
	if i==Ship.NET:
		return Rect2(pos+Vector2(183,384),Vector2(184,48))
	if i==Ship.TALL_MAST:
		return Rect2(pos+Vector2(376,384),Vector2(165,48))
	return Rect2(pos+Vector2(i%4*179,floori(i/4.)*192),Vector2(167,178))

func materials() -> Dictionary:
	var totals := {"Rock":0,"Stick":0}
	for item in items+hotbar:
		if item.get("category")=="Crafting":
			totals[item.name] = totals.get(item.name,0)+item.get("count",1)
	return totals

func draw_plans(o: Vector2):
	var counts := materials()
	var strip := Rect2(o+Vector2(70,571),Vector2(700,44))
	draw_rect(strip,Color("6f42191c"))
	draw_string(title,strip.position+Vector2(15,29),"MATERIALS",HORIZONTAL_ALIGNMENT_LEFT,-1,19,INK)
	var offset_x := 190.
	for name in counts:
		icon({"name":name},strip.position+Vector2(offset_x,22),self,.46)
		draw_string(title,strip.position+Vector2(offset_x+26,29),"%s  ×  %d"%[name,counts[name]],HORIZONTAL_ALIGNMENT_LEFT,-1,17,INK)
		offset_x+=132.
	for i in Ship.NET:
		var box := card_rect(i)
		var lit := hovered==i
		draw_rect(box,Color("ffebb9") if lit else Color("efd59b"))
		frame(box,RED if lit else INK,2)
		var field := box.grow_individual(-6,-6,-6,-58)
		draw_rect(field,Color("266470") if lit else Color("193e49"))
		for x in range(8,155,14):
			draw_line(field.position+Vector2(x,0),field.position+Vector2(x,114),Color("bdeadd14"))
		for y in range(8,114,14):
			draw_line(field.position+Vector2(0,y),field.position+Vector2(155,y),Color("bdeadd14"))
		if not illustrations.has(i):
			illustrations[i] = illustration(i)
		for face in illustrations[i]:
			draw_colored_polygon(Transform2D(0.,field.get_center())*face[1],face[2])
		draw_string(title,box.position+Vector2(0,146),"Straight hull" if i==Ship.HULL else Ship.NAMES[i],HORIZONTAL_ALIGNMENT_CENTER,167,24,INK)
		draw_string(title,box.position+Vector2(0,167),"One edge" if i==Ship.HULL else "%d kg" % Ship.MASS[i],HORIZONTAL_ALIGNMENT_CENTER,167,16,RED)
	var mode := mode_box()
	draw_rect(mode,Color("307982") if mode.has_point(pointer) else Color("193e49"))
	draw_string(title,mode.position+Vector2(0,31),"Rounded hull",HORIZONTAL_ALIGNMENT_CENTER,mode.size.x,19,Color("fff0ce"))
	var net := card_rect(Ship.NET)
	draw_rect(net,Color("24636b") if hovered==Ship.NET else Color("193e49"))
	for j in 5:
		var offset := net.position+Vector2(10,8)
		draw_line(offset+Vector2(j*8,0),offset+Vector2(j*8,32),Color("ecd39a"),1.5)
		draw_line(offset+Vector2(0,j*8),offset+Vector2(32,j*8),Color("ecd39a"),1.5)
	draw_string(title,net.position+Vector2(44,31),"Climbing net",HORIZONTAL_ALIGNMENT_CENTER,136,19,Color("fff0ce"))
	var tall := card_rect(Ship.TALL_MAST)
	draw_rect(tall,RED if hovered==Ship.TALL_MAST else Color("783423"))
	var spar := tall.position+Vector2(26,6)
	draw_line(spar,spar+Vector2(0,36),Color("ffdc92"),3)
	draw_line(spar+Vector2(-15,4),spar+Vector2(15,4),Color("ffdc92"),2)
	draw_colored_polygon(PackedVector2Array([spar+Vector2(-13,6),spar+Vector2(13,6),spar+Vector2(10,26),spar+Vector2(-10,26)]),Color("fff0ce"))
	draw_string(title,tall.position+Vector2(43,31),"Tall mast",HORIZONTAL_ALIGNMENT_CENTER,115,21,Color("fff0ce"))
	var remove := card_rect(Ship.NAMES.size())
	draw_rect(remove,RED if hovered==Ship.NAMES.size() else Color("663124"))
	draw_string(title,remove.position+Vector2(0,32),"Remove piece",HORIZONTAL_ALIGNMENT_CENTER,remove.size.x,20,Color("fff0ce"))
	var help := "Round the targeted deck and reuse its panels" if mode.has_point(pointer) else "Choose a plan to equip the mallet"
	if hovered>=0:
		help = ["Start on dry sand or extend a deck edge","Fit a single panel to an open edge","Support a deck above","Connect two decks","Guard an open edge","Catch wind to drive the ship","Steer and adjust sails","Add weight to the ship","Hang a net from a hull section","13.5 m mast   ·   2.25× sail area   ·   820 kg","Aim at a piece and click to remove it"][hovered]
	draw_rect(Rect2(o+Vector2(70,665),Vector2(700,42)),INK)
	draw_string(title,o+Vector2(0,693),help if can_build else "Shipbuilding is available in solo play",HORIZONTAL_ALIGNMENT_CENTER,840,20,Color("ffecbf"))

# Project the visible faces of each timber onto the card once.
func illustration(kind: int) -> Array:
	var view := Basis(Vector3.RIGHT,.49)*Basis(Vector3.UP,-.62)
	var faces := []
	var bounds := Rect2()
	for item in Ship.parts(kind):
		if item[2]==null:
			continue
		var rot := Basis.from_euler(Vector3(item[4] if item.size()>4 else 0.,item[6] if item.size()>6 else 0.,item[5] if item.size()>5 else 0.))
		var axes := view*rot
		for axis in 3:
			var normal := axes[axis]*signf(axes[axis].z)
			if absf(normal.z)<.001:
				continue
			var center: Vector3 = view*item[0]+normal*item[1][axis]*.5
			var u: Vector3 = axes[(axis+1)%3]*item[1][(axis+1)%3]*.5
			var v: Vector3 = axes[(axis+2)%3]*item[1][(axis+2)%3]*.5
			var poly := PackedVector2Array()
			for pt in [center-u-v,center+u-v,center+u+v,center-u+v]:
				var q := Vector2(pt.x,-pt.y)
				bounds = Rect2(q,Vector2.ZERO) if faces.is_empty() and poly.is_empty() else bounds.expand(q)
				poly.append(q)
			var color: Color = item[2]
			faces.append([center.z,poly,color.lightened(.13+.15*normal.y)])
	faces.sort_custom(func(a,b): return a[0]<b[0])
	var scale_by := minf(132./bounds.size.x,97./bounds.size.y)
	for face in faces:
		face[1] = Transform2D(0.,Vector2.ONE*scale_by,0.,-bounds.get_center()*scale_by)*face[1]
	return faces

static func cost(index: int) -> Dictionary:
	return FLAG_COST if TOOLS[index].name=="Flag" else TOOL_COST

func available_count(label: String) -> int:
	var total := 0
	for item in items+hotbar:
		if item.get("name")==label:
			total+=item.get("count",1)
	return total

func affordable(index: int) -> bool:
	for label in cost(index):
		if available_count(label)<cost(index)[label]:
			return false
	return true

func recipe_box(index: int) -> Rect2:
	return Rect2(origin()+Vector2(72+index%2*355,126+floori(index*.5)*219),Vector2(340,204))

func draw_recipes(o: Vector2) -> void:
	for i in TOOLS.size():
		var box := recipe_box(i)
		var p := box.position
		var ready := affordable(i)
		var lit := box.has_point(pointer)
		draw_rect(box,Color("ffebb9") if lit else Color("efd59b"))
		frame(box,RED if lit else INK,2)
		icon(TOOLS[i],p+Vector2(57,65),self)
		draw_string(title,p+Vector2(112,37),TOOLS[i].name,HORIZONTAL_ALIGNMENT_LEFT,-1,27,INK)
		var y := 67
		for label in cost(i):
			var have := available_count(label)
			var need: int = cost(i)[label]
			draw_string(title,p+Vector2(112,y),"%s   %d / %d"%["Bottle" if label==BOTTLE.name else label,have,need],HORIZONTAL_ALIGNMENT_LEFT,-1,19,INK if have>=need else RED)
			y+=26
		draw_string(script_font,p+Vector2(0,131),TOOLS[i].description,HORIZONTAL_ALIGNMENT_CENTER,340,21,INK)
		draw_rect(Rect2(p+Vector2(12,149),Vector2(316,43)),(RED if lit else Color("195560")) if ready else Color("80654a"))
		draw_string(title,p+Vector2(0,178),"CRAFT" if ready else "Missing materials",HORIZONTAL_ALIGNMENT_CENTER,340,20,Color("ffedbc"))
	var hint := "Equip in your hotbar, then left-click to use."
	if not notices.is_empty() and notices[0].time>0.:
		hint = notices[0].text
	draw_string(script_font,o+Vector2(0,600),hint,HORIZONTAL_ALIGNMENT_CENTER,840,24,INK)
