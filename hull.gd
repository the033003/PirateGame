extends RefCounted

# Stations run from the stem (-Z) to the transom (+Z).
const PITCH := 2.6
const DECK_HEIGHT := 3.2
const TAR := Color("372e28")
const OAK := Color("875d40")
const CAP := Color("a67d58")
const IRON := Color("464343")

var sections := []
var shapes := []
var samples := []
var stern_point := Vector3.ZERO
var depth := 0.
var volume := 0.
var centroid := Vector3.ZERO
var surface := SurfaceTool.new()
var mesh: ArrayMesh
var level := 0
var covered := false
var perimeter := {}
var panels := {}
var panel_shapes := {}
var panel_lengths := {}
var ground_points := []
var deck_rows := {}
# Shared layout with tools/ship_art.py. Do not squeeze a fixed number of
# boards across the changing beam of the bow.
const BOARD := PITCH / 8.
const DECK := ["b8926d","ae8866","b68e69","b18a66","bb9772","b58f6d","ae8664","b99370"]
var run := Vector2.ZERO
var rail_paths := {}
var brace_limits := {}
var deck_above := {}

var waterline: ImageTexture

func _init(decks: Dictionary, floor_index := 0,has_upper := false,landings: Array = [],support = null):
	covered = has_upper
	level = floor_index
	var rows := {}
	var below := {}
	var beam := 0.
	for c in decks:
		if c.y==level-1:
			below[c.z] = true
		if c.y==level+1:
			deck_above[Vector2i(c.x,c.z)] = true
		if c.y!=level:
			continue
		for d in 4:
			var direction: Vector3i = [Vector3i.FORWARD,Vector3i.LEFT,Vector3i.BACK,Vector3i.RIGHT][d]
			if not decks.has(c+direction):
				perimeter[Vector4i(c.x,c.y,c.z,d)] = Vector3(c.x,0,c.z)*PITCH+Vector3(direction)*PITCH*.5
		var x: float = c.x*PITCH
		var row: Vector2 = rows.get(c.z,Vector2(x,x))
		rows[c.z] = Vector2(minf(row.x,x),maxf(row.y,x))
		beam = maxf(beam,rows[c.z].y-rows[c.z].x+PITCH)
	deck_rows = rows
	var zs := rows.keys()
	zs.sort()
	var first: float = (zs.front()-.5)*PITCH
	var last: float = (zs.back()+.5)*PITCH
	var length := last-first
	# A short raised deck needs a flush end where the ship continues.
	# Projecting a second stem there would roof over the stair landing.
	var flush_bow := below.has(zs.front()-1)
	var flush_stern := below.has(zs.back()+1)
	depth = clampf(.46+beam*.135+length*.037,.95,3.6)
	var bow := minf(beam*.94,length*.48+1.1)
	var stern := minf(beam*.32,length*.21+.45)
	# Smooth the port and starboard envelopes separately. Keep every tile
	# inside the waterway, even where a deck steps out by a whole cell.
	var boundaries := []
	for i in range(roundi(length/PITCH)*4+1):
		var z := first+i*PITCH*.25
		var limits := Vector2(INF,-INF)
		for k in zs:
			var d := maxf(absf(z-k*PITCH)-PITCH*.5,0.)
			var inset := d*d/(PITCH*1.65)
			limits.x = minf(limits.x,rows[k].x+inset)
			limits.y = maxf(limits.y,rows[k].y-inset)
		var extra := PITCH*.5+.23+minf(.65,beam*.058)*sin(PI*(z-first)/length)
		boundaries.append(limits+Vector2(-extra,extra))
	for i in boundaries.size():
		var ends: Vector2 = boundaries[i]
		var avg: Vector2 = (boundaries[maxi(0,i-1)]+2.*ends+boundaries[mini(i+1,boundaries.size()-1)])*.25
		var port := minf(ends.x,avg.x)
		var starboard := maxf(ends.y,avg.y)
		# A partial upper deck uses the same rail footprint as the wall
		# supporting it wherever the row of deck tiles matches below.
		if support:
			var station_z := first+i*PITCH*.25
			var row := clampi(roundi(station_z/PITCH),zs.front(),zs.back())
			if rows.has(row) and rows[row]==support.deck_rows.get(row):
				for station_below in support.sections:
					if is_equal_approx(station_below.z,station_z):
						port = station_below.left[12].x
						starboard = station_below.right[12].x
						break
		var mid := (port+starboard)*.5
		var half := (starboard-port)*.5
		if i==0 and not flush_bow:
			for j in 14:
				var u := j/14.
				station(first-bow*(1.-u),mid,lerpf(.055,half,sin(u*PI*.5)),.36+.64*sin(u*PI*.5),.56*pow(1.-u,2))
		var t := float(i)/(boundaries.size()-1)
		station(first+t*length,mid,half,1.,.27*pow(t,4))
		if i==boundaries.size()-1 and not flush_stern:
			for j in range(1,9):
				var u := j/8.
				station(last+stern*u,mid,half*(1.-.32*u*u),1.-.42*u*u,.27+.22*u)
	# Mitre the end stations. The transom and sides share the very same
	# corners at each strake, even on a wide or raised stern.
	for end in [sections.front(),sections.back()]:
		var direction := -1. if end==sections.front() else 1.
		for side in ["left","right"]:
			var line: Array = end[side]
			for k in range(12,line.size()):
				line[k].z += direction*(absf(line[k].x-end.mid)-end.half)
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	for i in range(1,sections.size()):
		join_sections(sections[i-1],sections[i],i)
	for end in [sections.front(),sections.back()]:
		if level==0:
			for k in 12:
				quad(end.left[k],end.right[k],end.right[k+1],end.left[k+1],band(k))
		var a: Vector3 = end.left[12]
		var b: Vector3 = end.right[12]
		var gaps := []
		for landing: Vector3 in landings:
			if is_equal_approx(landing.z,end.z):
				gaps.append(landing.x)
		var count := maxi(1,roundi(a.distance_to(b)/1.4))
		var cuts := [0.,1.]
		for i in range(1,count):
			var t := float(i)/count
			if gaps.all(func(x): return absf(x-lerpf(a.x,b.x,t))>1.35):
				cuts.append(t)
		for x in gaps:
			for edge in [x-1.12,x+1.12]:
				if edge>a.x+.18 and edge<b.x-.18:
					cuts.append(inverse_lerp(a.x,b.x,edge))
		cuts.sort()
		for i in cuts.size()-1:
			var l := a.lerp(b,cuts[i])
			var r := a.lerp(b,cuts[i+1])
			if gaps.any(func(x): return absf(x-(l.x+r.x)*.5)<1.12):
				continue
			var normal := Vector3.FORWARD if end==sections.front() else Vector3.BACK
			var saved := surface
			var id := start_panel(l,r,normal)
			var p := []
			var q := []
			for k in end.left.size():
				p.append(end.left[k].lerp(end.right[k],cuts[i]))
				q.append(end.left[k].lerp(end.right[k],cuts[i+1]))
			run = Vector2(l.x,r.x)
			build_panel(p,q,id,normal,i>0)
			surface = saved
	if level==0:
		detail()
	for id in panels:
		var builder: SurfaceTool = panels[id]
		builder.generate_normals()
		builder.generate_tangents()
		panels[id] = builder.commit()
	surface.generate_normals()
	surface.generate_tangents()
	mesh = surface.commit()
	centroid /= volume
	if level>0:
		return
	var strip := Image.create(256,1,false,Image.FORMAT_RGF)
	var j := 1
	for i in 256:
		var z := lerpf(sections.front().z,sections.back().z,i/255.)
		while j<sections.size()-1 and z>sections[j].z:
			j += 1
		var a: Dictionary = sections[j-1]
		var b: Dictionary = sections[j]
		var f := inverse_lerp(a.z,b.z,z)
		strip.set_pixel(i,0,Color(lerpf(a.mid,b.mid,f),lerpf(a.half,b.half,f),0))
	waterline = ImageTexture.create_from_image(strip)

func station(z: float,mid: float,half: float,scale: float,rise: float):
	var s := {"left":[],"right":[],"mid":mid,"half":half,"z":z,"depth":depth*scale}
	for side in [-1,1]:
		var line: Array = s.left if side<0 else s.right
		for j in 13:
			var angle := j*PI/24.
			var x := half*(.025+.975*sin(angle))
			line.append(Vector3(mid+side*x,-.02-(s.depth-.02)*cos(angle),z))
		var h := .88+rise
		for v in [Vector2(.99,.13),Vector2(1.012,.19),Vector2(1.012,.26),Vector2(.98,.29),Vector2(.955,.79),Vector2(.97,.83),Vector2(.97,.93),Vector2(.935,.94),Vector2(.935,1.),Vector2(.88,1.),Vector2(.88,.92),Vector2(.92,.18),Vector2(.94,0.)]:
			line.append(Vector3(mid+side*(half+(v.x-1.)*minf(half,2.2)),v.y*h,z))
	# Arc length along each side, independent of the normal of a single
	# facet. A changing bow angle must never rotate the wood grain by 90?.
	for line in ["left","right"]:
		s[line+"_run"] = 0.
		if not sections.is_empty():
			var prev: Dictionary = sections.back()
			s[line+"_run"] = prev[line+"_run"]+prev[line][12].distance_to(s[line][12])
	sections.append(s)

func band(k: int) -> Color:
	if k<7: return Color("493629").lightened(.012*(k%2))
	if k<12: return OAK.darkened(.09*(k%2))
	return [TAR,TAR,TAR,OAK,OAK,OAK,OAK,CAP,CAP,CAP,OAK,OAK,TAR][k-12]

func start_panel(a: Vector3,b: Vector3,normal: Vector3) -> Vector4i:
	var best := INF
	var id := Vector4i.ZERO
	for edge in perimeter:
		var facing: Vector3 = [Vector3.FORWARD,Vector3.LEFT,Vector3.BACK,Vector3.RIGHT][edge.w]
		var score := ((a+b)*.5).distance_squared_to(perimeter[edge])+2.*(1.-normal.dot(facing))
		if score<best:
			id = edge
			best = score
	if not panels.has(id):
		panels[id] = SurfaceTool.new()
		panels[id].begin(Mesh.PRIMITIVE_TRIANGLES)
		panels[id].set_smooth_group(-1)
		panel_shapes[id] = []
		rail_paths[id] = []
		panel_lengths[id] = 0.
	panel_lengths[id] += a.distance_to(b)
	surface = panels[id]
	return id

func join_sections(a: Dictionary,b: Dictionary,index: int):
	var body := []
	var base := surface
	for line in ["left","right"]:
		var p: Array = a[line]
		var q: Array = b[line]
		var outward := Vector3.LEFT if line=="left" else Vector3.RIGHT
		run = Vector2(a[line+"_run"],b[line+"_run"])
		var row := roundi((a.z+b.z)*.5/PITCH)
		var x: float = (a.mid+b.mid)*.5
		if deck_rows.has(row):
			x = deck_rows[row].x-PITCH*.5 if line=="left" else deck_rows[row].y+PITCH*.5
		var l := Vector3(x,-.02,a.z)
		var r := Vector3(x,-.02,b.z)
		if not deck_rows.has(row):
			l.x = a.mid
			r.x = b.mid
		deck_fill(p[12],q[12],r,l)
		if level==0:
			for k in 12:
				strake(p[k],q[k],p[k+1],q[k+1],band(k),k*.37)
			for k in [0,4,8,12]:
				body.append(p[k])
				body.append(q[k])
			for k in [7,8,9,10,11]:
				beam_between(p[k]+outward*.018,q[k]+outward*.018,.027 if k%2==0 else .011,TAR)
		else:
			var down := Vector3.DOWN*.34
			quad(p[12],q[12],q[12]+down,p[12]+down,TAR)
			quad(p[12]+down,q[12]+down,r+down,l+down,OAK)
			quad(l,r,r+down,l+down,TAR)
			quad(l,p[12],p[12]+down,l+down,TAR)
			quad(r,q[12],q[12]+down,r+down,TAR)
			shapes.append([p[12],q[12],l,r,p[12]+down,q[12]+down,l+down,r+down])
		var id := start_panel(p[12],q[12],outward)
		build_panel(p,q,id,outward,index%2==0 and index>=12)
		surface = base
	if level==0:
		shapes.append(body)
		for line in [a.left,a.right]:
			for k in range(0,13,2):
				ground_points.append(line[k])
		quad(a.left[0],b.left[0],b.right[0],a.right[0],TAR)
		# Continuous backing below the gaps between deck planks.
		quad(a.left[12],a.right[12],b.right[12],b.left[12],TAR)
	var half: float = (a.half+b.half)*.5
	var d: float = (a.depth+b.depth)*.5
	var area: float = half*(b.z-a.z)
	for side in [-1,1]:
		var pos := Vector3((a.mid+b.mid)*.5+side*half*.53,-d,(a.z+b.z)*.5)
		samples.append([pos,area,d])
		volume += area*d
		centroid += pos*area*d

func build_panel(p: Array,q: Array,id: Vector4i,outward: Vector3,rib: bool):
	rail_paths[id].append([p[22],q[22]])
	for k in range(12,p.size()-1):
		if k==23:
			plank_wall(p[24],q[24],p[23],q[23],-outward,OAK,3)
		elif k==16:
			plank_wall(p[k],q[k],p[k+1],q[k+1],outward,OAK,2)
		else:
			strake(p[k],q[k],p[k+1],q[k+1],band(k),k*.37)
	# Close the underside and both end grains so a removed neighbouring
	# section exposes solid timber rather than a hollow wall.
	quad(p[12],q[12],q.back(),p.back(),TAR)
	panel_end(p,outward)
	panel_end(q,outward)
	beam_between(p[22],q[22],.052,CAP)
	beam_between(p[21],q[21],.043,CAP)
	if rib:
		var foot: Vector3 = q.back()-outward*.036
		var cap: Vector3 = q[22]-outward*.036
		beam_between(foot,cap,.065,TAR)
	panel_shapes[id].append([p[12],q[12],p[21],q[21],p.back(),q.back(),p[22],q[22]])
	if covered and deck_above.has(Vector2i(id.x,id.z)):
		var high_p := Vector3(p[12].x,DECK_HEIGHT-.3,p[12].z)
		var high_q := Vector3(q[12].x,DECK_HEIGHT-.3,q[12].z)
		var in_p: Vector3 = high_p+(p[22]-p[21])
		var in_q: Vector3 = high_q+(q[22]-q[21])
		plank_wall(p[21],q[21],high_p,high_q,outward,OAK,7)
		plank_wall(p[22],q[22],in_p,in_q,-outward,OAK,7)
		quad(high_p,high_q,in_q,in_p,TAR)
		quad(p[21],q[21],q[22],p[22],TAR)
		for i in 7:
			var f := i/7.
			var g := (i+1)/7.
			quad(p[21].lerp(high_p,f),p[21].lerp(high_p,g),p[22].lerp(in_p,g),p[22].lerp(in_p,f),OAK)
			quad(q[21].lerp(high_q,f),q[21].lerp(high_q,g),q[22].lerp(in_q,g),q[22].lerp(in_q,f),OAK)
		for y in [1.64,DECK_HEIGHT-.48]:
			var lo := Vector3(high_p.x,y,high_p.z)
			var hi := Vector3(high_q.x,y,high_q.z)
			beam_between(lo,hi,.036,TAR)
		panel_shapes[id].append([p[21],q[21],p[22],q[22],high_p,high_q,in_p,in_q])

func panel_end(edge: Array,outward: Vector3):
	var section := PackedVector2Array()
	for i in range(12,edge.size()):
		section.append(Vector2(edge[i].dot(outward),edge[i].y))
	surface.set_color(OAK.srgb_to_linear())
	var triangles := Geometry2D.triangulate_polygon(section)
	for index in range(0,triangles.size(),3):
		# Match the breaks in the two boarded faces exactly. Omitting
		# these intermediate vertices creates T-junctions at cut ends.
		var ids := [triangles[index]+12,triangles[index+1]+12,triangles[index+2]+12]
		var center: Vector3 = (edge[ids[0]]+edge[ids[1]]+edge[ids[2]])/3.
		for i in 3:
			var a: int = ids[i]
			var b: int = ids[(i+1)%3]
			var steps := 1
			if mini(a,b)==16 and maxi(a,b)==17: steps = 2
			if mini(a,b)==23 and maxi(a,b)==24: steps = 3
			var reverse := (steps==3 and a==23) or (steps==2 and a==17)
			var start: Vector3 = edge[b if reverse else a]
			var end: Vector3 = edge[a if reverse else b]
			for j in steps:
				var left := start if j==0 else start.lerp(end,float(j)/steps)
				var right := end if j+1==steps else start.lerp(end,float(j+1)/steps)
				for v: Vector3 in [center,right,left] if reverse else [center,left,right]:
					surface.set_uv(Vector2(v.dot(outward),v.y))
					surface.add_vertex(v)

# Clip the infill against the same parallel plank grid as every deck tile.
# Only the outer spans are filled, leaving intentional upper deck holes open.
func trim_board(points: Array,limit: float,side: float) -> Array:
	var result := []
	var prev: Vector3 = points.back()
	for pt: Vector3 in points:
		if ((prev.x-limit)*side<0.) != ((pt.x-limit)*side<0.):
			result.append(prev.lerp(pt,inverse_lerp(prev.x,pt.x,limit)))
		if (pt.x-limit)*side>=0.:
			result.append(pt)
		prev = pt
	return result

func deck_fill(a: Vector3,b: Vector3,c: Vector3,d: Vector3):
	if level>0:
		quad(a,b,c,d,TAR)
	var low := floori(minf(minf(a.x,b.x),minf(c.x,d.x))/BOARD)
	var high := ceili(maxf(maxf(a.x,b.x),maxf(c.x,d.x))/BOARD)
	for n in range(low,high):
		var start := n*BOARD+.0035
		var end := (n+1)*BOARD-.0035
		var polygon := trim_board([a,b,c,d],start,1.)
		if polygon.size()<3:
			continue
		polygon = trim_board(polygon,end,-1.)
		if polygon.size()<3:
			continue
		var slot := posmod(n+4,8)
		var tint := Color(DECK[slot]).srgb_to_linear()
		surface.set_color(tint)
		for j in range(2,polygon.size()):
			var p: Vector3 = polygon[0]
			var q: Vector3 = polygon[j-1]
			var r: Vector3 = polygon[j]
			var cross := (q-p).cross(r-p)
			if cross.length_squared()<1.e-12:
				continue
			# The port and starboard boundaries run in opposite order.
			# Both top skins need an upward normal and the same tangent.
			if cross.y>0.:
				var temp := q
				q = r
				r = temp
			for v: Vector3 in [p,q,r]:
				var u := v.z+slot*1.37
				surface.set_uv(Vector2(u,1.+v.x+.73*slot))
				surface.add_vertex(Vector3(v.x,0,v.z))
			for v: Vector3 in [p,r,q]:
				surface.set_uv(Vector2(v.z,v.x))
				surface.add_vertex(Vector3(v.x,-.018,v.z))
		for j in polygon.size():
			var m: Vector3 = polygon[j-1]
			var k: Vector3 = polygon[j]
			if m.distance_squared_to(k)>1.e-12:
				m.y = 0.
				k.y = 0.
				quad(m,k,k+Vector3.DOWN*.018,m+Vector3.DOWN*.018,TAR)

func strake(l: Vector3,r: Vector3,top_l: Vector3,top_r: Vector3,tint: Color,offset: float):
	surface.set_color(tint.srgb_to_linear())
	var vertices := [l,top_l,top_r,r]
	var uv := [Vector2(run.x,offset),Vector2(run.x,offset+l.distance_to(top_l)),
		Vector2(run.y,offset+r.distance_to(top_r)),Vector2(run.y,offset)]
	for i in [0,1,2,0,2,3]:
		surface.set_uv(uv[i])
		surface.add_vertex(vertices[i])

func plank_wall(a: Vector3,b: Vector3,top_a: Vector3,top_b: Vector3,normal: Vector3,tint: Color,rows: int):
	for i in rows:
		var start := float(i)/rows
		var stop := float(i+1)/rows
		var l := a.lerp(top_a,start)
		var r := b.lerp(top_b,start)
		var high_l := top_a if i==rows-1 else a.lerp(top_a,stop)
		var high_r := top_b if i==rows-1 else b.lerp(top_b,stop)
		strake(l,r,high_l,high_r,tint.darkened(.055*(i%2)),i*.43)
		if i>0:
			beam_between(l+normal*.004,r+normal*.004,.008,TAR)

func quad(a: Vector3,b: Vector3,c: Vector3,d: Vector3,color: Color):
	var tint := color.srgb_to_linear()
	if color==IRON:
		tint.a = .75
	elif color==Color("42291d"):
		tint.a = .25
	surface.set_color(tint)
	# Project in ship space so neighbouring sections share the grain.
	var normal := (b-a).cross(d-a).abs()
	var along := Vector3.BACK
	var across := Vector3.UP
	if normal.y>maxf(normal.x,normal.z):
		across = Vector3.RIGHT
	elif normal.z>normal.x:
		along = Vector3.RIGHT
	for v in [a,b,c,a,c,d]:
		surface.set_uv(Vector2(v.dot(along),v.dot(across)))
		surface.add_vertex(v)

func beam_between(a: Vector3,b: Vector3,r: float,color: Color):
	tube(surface,a,b,r,color)

# A shared, capped tube for rigging, wooden mouldings and climbing-net
# lashings. Unwrap by distance along the line, regardless of its bearing.
static func tube(tool: SurfaceTool,a: Vector3,b: Vector3,r: float,color: Color):
	var length := a.distance_to(b)
	if length<.00001:
		return
	var axis := (b-a)/length
	var u := axis.cross(Vector3.UP if absf(axis.y)<.98 else Vector3.RIGHT).normalized()*r
	var tint := color.srgb_to_linear()
	var rope := color==Color("42291d") or color==Color("a88861")
	if rope: tint.a = .25
	if color==IRON: tint.a = .75
	tool.set_color(tint)
	var sides := 10 if r>=.04 else 6
	var wrap := 1. if rope else TAU*r
	for i in sides:
		var p := u.rotated(axis,i*TAU/sides)
		var q := u.rotated(axis,((i+1)%sides)*TAU/sides)
		var v0 := wrap*i/sides
		var v1 := wrap*(i+1)/sides
		var verts := [a+p,b+p,b+q,a+q]
		var uv := [Vector2(0,v0),Vector2(length,v0),Vector2(length,v1),Vector2(0,v1)]
		for k in [0,1,2,0,2,3]:
			tool.set_uv(uv[k])
			tool.add_vertex(verts[k])
		for pt: Vector3 in [a,a+p,a+q,b,b+q,b+p]:
			var local := pt-a
			tool.set_uv(Vector2(local.dot(u),local.dot(axis.cross(u)))/r)
			tool.add_vertex(pt)

func rail_point(side: String,z: float) -> Vector3:
	for j in range(1,sections.size()):
		var a: Vector3 = sections[j-1][side][21]
		var b: Vector3 = sections[j][side][21]
		if b.z>=z:
			return a.lerp(b,clampf(inverse_lerp(a.z,b.z,z),0.,1.))
	return sections.back()[side][21]

func detail():
	var start: Dictionary = sections.front()
	var tip := Vector3(start.mid,1.28,start.z)
	var length := clampf(depth*1.85,1.7,6.)
	var pole := tip+Vector3(0,length*.37,-length)
	var heel := tip+Vector3(0,-.6,1.7)
	var axis := (pole-heel).normalized()
	beam_between(heel,pole,.115,TAR)
	# Seat the inboard heel in a pair of timber bitts.
	for s in [-1,1]:
		var foot: Vector3 = Vector3(heel.x+.14*s,0.,heel.z-.09)
		beam_between(foot,foot+Vector3.UP*.93,.085,OAK)
	beam_between(heel+Vector3(-.24,-.12,-.09),heel+Vector3(.24,-.12,-.09),.075,TAR)
	for t in [.025,.42,.91]:
		var p := heel.lerp(pole,t)
		beam_between(p,p+axis*.09,.124,IRON)
	beam_between(pole,tip-Vector3.UP*1.42,.033,TAR)
	beam_between(tip-Vector3.UP*1.68,tip+Vector3.UP*.32,.12,TAR)
	var aft: Dictionary = sections.back()
	stern_point = Vector3(aft.mid,1.47,aft.z+.24)
	for line in [aft.left,aft.right]:
		for k in range(0,13,2):
			ground_points.append(line[k])

func standing_rigging(masts: Array,rig_level := 0,keel = null) -> ArrayMesh:
	brace_limits.clear()
	surface = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rope := Color("42291d")
	var bow: Dictionary = sections.front()
	var stern: Dictionary = sections.back()
	var tip := Vector3(bow.mid,1.28,bow.z)
	var length := clampf(depth*1.85,1.7,6.)
	var last := tip+Vector3(0,length*.37,-length)+Vector3.UP*rig_level*DECK_HEIGHT
	if keel:
		var stem: Dictionary = keel.sections.front()
		var reach := clampf(keel.depth*1.85,1.7,6.)
		last = Vector3(stem.mid,1.28+reach*.37,stem.z-reach)
	masts.sort_custom(func(a,b): return a.z<b.z)
	for foot in masts:
		var peak: Vector3 = foot+Vector3.UP*8.85
		brace_limits[foot] = Vector2(PI,PI)
		beam_between(last,peak,.031,rope)
		last = peak
		for side in ["left","right"]:
			# Lead shrouds aft of the rotating yard. On a short hull the
			# transom bounds the lead, so keep both feet on the gunwale.
			var target := clampf(foot.z+5.8,bow.z+.87,stern.z-.87)
			var lift := Vector3.UP*rig_level*DECK_HEIGHT
			var roots := []
			for j in 3:
				var root := rail_point(side,target+(j-1)*.68)+lift
				var outward := Vector3.LEFT if side=="left" else Vector3.RIGHT
				var eye := root+outward*.055+Vector3.UP*.09
				beam_between(root-Vector3.UP*.21,eye,.042,IRON)
				beam_between(eye-outward*.048,eye+outward*.048,.065,OAK)
				roots.append(eye)
				allow_for_stay(foot,eye)
			var head := peak-Vector3.UP*.15
			for j in 3:
				beam_between(roots[j],head,.025,rope)
			for j in 12:
				var t := (j+.6)/16.
				beam_between(roots[0].lerp(head,t),roots[1].lerp(head,t),.016,rope)
				beam_between(roots[1].lerp(head,t),roots[2].lerp(head,t),.016,rope)
	for side in ["left","right"]:
		var anchor: Vector3 = stern[side][21]+Vector3.UP*rig_level*DECK_HEIGHT
		allow_for_stay(masts.back(),anchor)
		beam_between(last,anchor,.027,rope)
	surface.generate_normals()
	surface.generate_tangents()
	return surface.commit()

# Keep the yard in front of every shroud. Since each rope runs straight
# to the masthead, clearing its bearing also clears the ladder between them.
func allow_for_stay(foot: Vector3,anchor: Vector3):
	var delta := anchor-foot
	var side := 0 if delta.x>0 else 1
	var limits: Vector2 = brace_limits[foot]
	var clearance := atan2(delta.z,absf(delta.x))-deg_to_rad(3.)
	limits[side] = minf(limits[side],maxf(0.,clearance))
	brace_limits[foot] = limits
