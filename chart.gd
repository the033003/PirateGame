extends RefCounted
# A local chart of the terrain seen this round. Tiles retain only painted
# pixels, so islands can stream out without losing their discovered coasts.
const Ship := preload("res://ship.gd")
const Layout := preload("res://archipelago.gd")
const TILE := 128
const METRES := 2.
const RADIUS := 150.
const INK := Color("34271e")
const VERMILION := Color("af3824")
const LEGEND := ["Player","Ship","Waypoint","Uncharted"]
const SCALES := [.125,.25,.5,1.,1.4,2.,3.]
var tiles := {}
var visited := {}
var player := Vector2.ZERO
var waypoint := Vector2.INF
var markers := {}
const ICONS := ["Chest","Skull","Check","Star","Anchor"]
var menu_open := false
var picking := false
var menu_pos := Vector2.ZERO
var menu_point := Vector2.ZERO
var cursor := Vector2.ZERO
var hit_marker := Vector2.INF
var hit_waypoint := false
var pan := Vector2.ZERO
var panning := false
var level := 4
var elapsed := 0.
var last := Vector2.INF

func reset() -> void:
	tiles.clear()
	visited.clear()
	last = Vector2.INF
	waypoint = Vector2.INF
	markers.clear()
	close_menu()
	pan = Vector2.ZERO
	level = 4

func refresh(dt: float) -> bool:
	elapsed+=dt
	if elapsed<.12:
		return false
	elapsed = 0.
	return true

func explore(world: Node) -> void:
	var pos: Vector3 = world.crew.me.global_position
	player = Vector2(pos.x,pos.z)
	if player.distance_squared_to(last)<144.:
		return
	last = player
	var center := player.snapped(Vector2.ONE*12.)
	if visited.has(center):
		return
	# Wait for nearby island jobs instead of permanently painting them as sea.
	for offset in [Vector2(-1,-1),Vector2(-1,1),Vector2(1,-1),Vector2(1,1)]:
		var cell := Vector2i(((center+offset*RADIUS)/Layout.SPACING).round())
		if not world.active.has(cell) and Layout.occupied(cell,world.world_seed):
			last = Vector2.INF
			return
	visited[center] = true
	reveal(center,world.crew.ocean)

func reveal(center: Vector2,ocean: Node) -> void:
	var span := METRES*TILE
	var low := Vector2i(((center-Vector2.ONE*RADIUS)/span).floor())
	var high := Vector2i(((center+Vector2.ONE*RADIUS)/span).floor())
	for y in range(low.y,high.y+1):
		for x in range(low.x,high.x+1):
			var key := Vector2i(x,y)
			if not tiles.has(key):
				tiles[key] = {"image":Image.create(TILE,TILE,false,Image.FORMAT_RGBA8),"texture":null,"dirty":true}
			var tile: Dictionary = tiles[key]
			var img: Image = tile.image
			var base := Vector2(key)*span
			var local := (center-base)/METRES
			var radius := int(RADIUS/METRES)
			for j in range(maxi(0,int(local.y)-radius),mini(TILE,int(local.y)+radius)):
				var dx := ceili(sqrt(maxf(0.,radius*radius-pow(j-local.y,2))))
				for i in range(maxi(0,int(local.x)-dx),mini(TILE,int(local.x)+dx)):
					var old := img.get_pixel(i,j)
					if old.a>=1.:
						continue
					var point := base+(Vector2(i,j)+Vector2.ONE*.5)*METRES
					var edge := point.distance_to(center)+4.*sin(point.x*.13)*cos(point.y*.21)
					var alpha := 1.-smoothstep(RADIUS-26.,RADIUS,edge)
					if alpha<=old.a:
						continue
					var pigment := paint(ocean.bed_height(point))
					pigment.a = alpha
					img.set_pixel(i,j,pigment)
					tile.dirty = true

func paint(height: float) -> Color:
	if height< -5.: return Color("276778")
	if height< -1.5: return Color("418c94")
	if height<0.: return Color("80b6ab")
	if height<1.: return Color("f8db91")
	if height<5.: return Color("c3bd71")
	if height<13.: return Color("8eaa67")
	return Color("56805a")

func bounds(o: Vector2) -> Rect2:
	return Rect2(o+Vector2(55,116),Vector2(730,418))

func scale_factor() -> float:
	return SCALES[level]

func zoom(step: int) -> void:
	close_menu()
	level = clampi(level-step,0,SCALES.size()-1)

func screen(point: Vector2,rect: Rect2) -> Vector2:
	return rect.get_center()+(point-player-pan)*scale_factor()

func close_menu() -> void:
	menu_open = false
	picking = false

func menu_row(i: int) -> Rect2:
	return Rect2(menu_pos+Vector2(0,42*i),Vector2(232,42))

func icon_box(i: int) -> Rect2:
	return Rect2(menu_pos+Vector2(6+i*44,86),Vector2(44,48))

func open_menu(rect: Rect2) -> void:
	panning = false
	picking = false
	menu_open = true
	menu_pos = (cursor+Vector2(9,9)).min(rect.end-Vector2(240,146))
	menu_point = player+pan+(cursor-rect.get_center())/scale_factor()
	hit_waypoint = waypoint.is_finite() and menu_point.distance_to(waypoint)*scale_factor()<17.
	hit_marker = Vector2.INF
	var closest := 16.
	for point in markers:
		var distance := menu_point.distance_to(point)*scale_factor()
		if distance<closest:
			closest = distance
			hit_marker = point

func choose() -> void:
	if menu_row(0).has_point(cursor):
		waypoint = Vector2.INF if hit_waypoint else menu_point
	elif menu_row(1).has_point(cursor):
		if hit_marker.is_finite():
			markers.erase(hit_marker)
		else:
			picking = true
			return
	elif picking:
		for i in ICONS.size():
			if icon_box(i).has_point(cursor):
				markers[menu_point] = i
				break
	close_menu()

func input(event: InputEventMouse,o: Vector2) -> void:
	var rect := bounds(o)
	cursor = event.position
	if menu_open:
		if event is InputEventMouseButton and event.pressed:
			if event.button_index==MOUSE_BUTTON_LEFT:
				choose()
			elif event.button_index==MOUSE_BUTTON_RIGHT and rect.has_point(cursor):
				open_menu(rect)
			else:
				close_menu()
		return
	if event is InputEventMouseMotion and panning:
		pan-=event.relative/scale_factor()
	elif event is InputEventMouseButton:
		if event.button_index==MOUSE_BUTTON_LEFT:
			panning = event.pressed and rect.has_point(event.position)
			if event.double_click:
				pan = Vector2.ZERO
				panning = false
		elif event.pressed and event.button_index==MOUSE_BUTTON_RIGHT and rect.has_point(event.position):
			open_menu(rect)

# Intersect the ray from the chart center with the inset rectangular border.
func arrow_position(rect: Rect2,target: Vector2) -> Vector2:
	var delta := target-rect.get_center()
	var half := rect.size*.5-Vector2.ONE*17.
	return rect.get_center()+delta/maxf(absf(delta.x)/half.x,absf(delta.y)/half.y)

func helms(boat) -> Array[Vector2]:
	var points: Array[Vector2] = []
	if is_instance_valid(boat):
		for cell in boat.fittings:
			if boat.fittings[cell]==Ship.WHEEL:
				var pos: Vector3 = boat.to_global(Ship.point(cell))
				points.append(Vector2(pos.x,pos.z))
	return points

func draw(c: Control,o: Vector2,world: Node) -> void:
	var rect := bounds(o)
	var scale := scale_factor()
	c.draw_rect(rect,Color("354952"))
	var span := TILE*METRES*scale
	var low := Vector2i(((player+pan-rect.size*.5/scale)/(TILE*METRES)).floor())
	for y in range(low.y,low.y+ceili(rect.size.y/span)+2):
		for x in range(low.x,low.x+ceili(rect.size.x/span)+2):
			var key := Vector2i(x,y)
			if not tiles.has(key):
				continue
			var tile: Dictionary = tiles[key]
			var dest := Rect2(screen(Vector2(key)*TILE*METRES,rect),Vector2.ONE*span)
			var clipped := dest.intersection(rect)
			if not clipped.has_area():
				continue
			if tile.texture==null:
				tile.texture = ImageTexture.create_from_image(tile.image)
			elif tile.dirty:
				tile.texture.update(tile.image)
			tile.dirty = false
			var src := Rect2((clipped.position-dest.position)/(METRES*scale),clipped.size/(METRES*scale))
			c.draw_texture_rect_region(tile.texture,clipped,src)
	var step := 100.*scale
	while step<60.: step*=2.
	var zero := screen(Vector2.ZERO,rect)
	var grid := Color("f1dbab28")
	var x := rect.position.x+fposmod(zero.x-rect.position.x,step)
	while x<rect.end.x:
		c.draw_line(Vector2(x,rect.position.y),Vector2(x,rect.end.y),grid)
		x+=step
	var y := rect.position.y+fposmod(zero.y-rect.position.y,step)
	while y<rect.end.y:
		c.draw_line(Vector2(rect.position.x,y),Vector2(rect.end.x,y),grid)
		y+=step
	c.draw_rect(rect,INK,false,3.)
	c.draw_string(c.title,rect.position+Vector2(13,27),"N ↑",HORIZONTAL_ALIGNMENT_LEFT,-1,20,Color("ffe6af"))
	var me := screen(player,rect)
	for point in markers:
		var spot := screen(point,rect)
		if rect.grow(-15).has_point(spot):
			pin(c,markers[point],spot)
	for helm in helms(world.yard.boat):
		var p := screen(helm,rect)
		if rect.grow(-16).has_point(p):
			if p.distance_to(me)<32.:
				c.draw_line(p,p+Vector2(27,-24),INK,2.)
				p+=Vector2(27,-24)
			marker(c,1,p)
	if waypoint.is_finite():
		var target := screen(waypoint,rect)
		if rect.grow(-12).has_point(target):
			marker(c,2,target)
		else:
			c.draw_set_transform(arrow_position(rect,target),(target-rect.get_center()).angle())
			var arrow := PackedVector2Array([Vector2(13,0),Vector2(-8,10),Vector2(-4,0),Vector2(-8,-10),Vector2(13,0)])
			c.draw_colored_polygon(arrow,Color("e03625"))
			c.draw_polyline(arrow,Color("ffedc3"),2.,true)
			c.draw_set_transform(Vector2.ZERO)
		c.draw_string(c.title,o+Vector2(589,86),"%d m"%roundi(waypoint.distance_to(player)),HORIZONTAL_ALIGNMENT_CENTER,124,21,VERMILION)
	if rect.grow(-13).has_point(me):
		marker(c,0,me,-world.crew.me.rotation.y)
	for i in LEGEND.size():
		var pos := o+Vector2(99+i*688./LEGEND.size(),569)
		marker(c,i,pos)
		c.draw_string(c.title,pos+Vector2(22,7),LEGEND[i],HORIZONTAL_ALIGNMENT_LEFT,-1,21,INK)
	c.draw_string(c.script_font,o+Vector2(0,612),"Drag to pan   ·   Scroll to zoom   ·   Double-click to center   ·   Right-click to mark",HORIZONTAL_ALIGNMENT_CENTER,840,19,INK)
	if menu_open:
		draw_menu(c)

func draw_menu(c: Control) -> void:
	var action := "Move" if waypoint.is_finite() else "Place"
	var rows := [("Remove" if hit_waypoint else action)+" Waypoint","Remove Marker" if hit_marker.is_finite() else "Add Marker"]
	var panel := Rect2(menu_pos,Vector2(232,136 if picking else 84))
	c.draw_rect(panel.grow(2),Color("dfbd81"))
	c.draw_rect(panel,INK)
	for i in rows.size():
		var row := menu_row(i)
		if row.has_point(cursor) or (i==1 and picking):
			c.draw_rect(row,VERMILION)
		c.draw_string(c.title,row.position+Vector2(14,28),rows[i],HORIZONTAL_ALIGNMENT_LEFT,-1,20,Color("ffe7b5"))
	if picking:
		for i in ICONS.size():
			var box := icon_box(i)
			if box.has_point(cursor):
				c.draw_rect(box,Color("d79d59"))
			pin(c,i,box.get_center())

func pin(c: Control,kind: int,pos: Vector2) -> void:
	c.draw_set_transform(pos)
	var paper := Color("ffedbd")
	c.draw_circle(Vector2.ZERO,15.,paper)
	c.draw_circle(Vector2.ZERO,13.,Color("183b44"))
	match ICONS[kind]:
		"Chest":
			c.draw_rect(Rect2(-9,-6,18,13),Color("bf682f"))
			c.draw_rect(Rect2(-9,-6,18,13),paper,false,1.5)
			c.draw_line(Vector2(-9,-1),Vector2(9,-1),INK,2.)
			c.draw_rect(Rect2(-2,-2,4,5),Color("ffcf48"))
		"Skull":
			c.draw_circle(Vector2(0,-2),8.,paper)
			c.draw_rect(Rect2(-5,3,10,6),paper)
			for side in [-1,1]:
				c.draw_circle(Vector2(3*side,-2),2.3,INK)
				c.draw_line(Vector2(2*side,6),Vector2(2*side,9),INK,1.)
		"Check":
			c.draw_polyline(PackedVector2Array([Vector2(-8,0),Vector2(-2,6),Vector2(8,-6)]),Color("94efac"),4.,true)
		"Star":
			var star := PackedVector2Array()
			for i in 10:
				star.append(Vector2.UP.rotated(i*PI/5.)*(11 if i%2==0 else 5))
			c.draw_colored_polygon(star,Color("ffcf48"))
		"Anchor":
			c.draw_arc(Vector2(0,-7),2.5,0,TAU,12,paper,2.,true)
			c.draw_line(Vector2(0,-4),Vector2(0,8),paper,2.)
			c.draw_line(Vector2(-5,-2),Vector2(5,-2),paper,2.)
			c.draw_arc(Vector2.ZERO,8.,0,PI,16,paper,2.,true)
	c.draw_set_transform(Vector2.ZERO)

func marker(c: Control,kind: int,pos: Vector2,angle := 0.) -> void:
	c.draw_set_transform(pos,angle)
	match kind:
		0:
			c.draw_circle(Vector2.ZERO,14.,INK)
			c.draw_colored_polygon(PackedVector2Array([Vector2(0,-12),Vector2(9,9),Vector2(0,5),Vector2(-9,9)]),Color("ffe587"))
		1:
			c.draw_circle(Vector2.ZERO,15.,Color("173545"))
			c.draw_colored_polygon(PackedVector2Array([Vector2(-10,4),Vector2(11,4),Vector2(6,10),Vector2(-6,10)]),Color("efae58"))
			c.draw_colored_polygon(PackedVector2Array([Vector2(-1,-12),Vector2(-1,2),Vector2(-10,2)]),Color.WHITE)
			c.draw_colored_polygon(PackedVector2Array([Vector2(1,-9),Vector2(10,2),Vector2(1,2)]),Color.WHITE)
		2:
			for signum in [-1,1]:
				var delta := Vector2(9,9*signum)
				c.draw_line(-delta,delta,Color("ffe9be"),8.,true)
				c.draw_line(-delta,delta,VERMILION,5.,true)
		3:
			c.draw_rect(Rect2(-11,-10,22,20),Color("354952"))
	c.draw_set_transform(Vector2.ZERO)
