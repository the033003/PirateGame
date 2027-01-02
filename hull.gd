extends RefCounted

# Stations run from the stem (-Z) to the transom (+Z).
const PITCH := 2.6
const DECK_HEIGHT := 3.2
const TAR := Color("301b19")
const OAK := Color("92502c")
const PAINT := Color("133e46")
const BRASS := Color("e9ac50")
var sections := []
var shapes := []
var samples := []
var stern_point := Vector3.ZERO
var bowsprit_tip := Vector3.ZERO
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
var deck_above := {}

var waterline: ImageTexture

func _init(decks: Dictionary, floor_index := 0,has_upper := false):
	covered = has_upper
	level = floor_index
	var rows := {}
	var beam := 0.
	for c in decks:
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
	depth = clampf(.46+beam*.135+length*.037,.95,3.6)
	var bow := minf(beam*.94,length*.48+1.1)
	var stern := minf(beam*.32,length*.21+.45)
	# Smooth the port and starboard envelopes separately. Keep every tile
	# inside the waterway, even where a deck steps out by a whole cell.
	var boundaries := []
	for i in range(zs.size()*4+1):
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
		var mid := (port+starboard)*.5
		var half := (starboard-port)*.5
		if i==0:
			for j in 14:
				var u := j/14.
				station(first-bow*(1.-u),mid,lerpf(.055,half,sin(u*PI*.5)),.36+.64*sin(u*PI*.5),.56*pow(1.-u,2))
		var t := float(i)/(boundaries.size()-1)
		station(first+t*length,mid,half,1.,.27*pow(t,4))
		if i==boundaries.size()-1:
			for j in range(1,9):
				var u := j/8.
				station(last+stern*u,mid,half*(1.-.32*u*u),1.-.42*u*u,.27+.22*u)
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(1,sections.size()):
		join_sections(sections[i-1],sections[i])
	for end in [sections.front(),sections.back()]:
		if level==0:
			for k in 12:
				quad(end.left[k],end.right[k],end.right[k+1],end.left[k+1],band(k))
		var a: Vector3 = end.left[12]
		var b: Vector3 = end.right[12]
		var count := maxi(1,roundi(a.distance_to(b)/1.4))
		for i in count:
			var l := a.lerp(b,float(i)/count)
			var r := a.lerp(b,float(i+1)/count)
			var normal := Vector3.FORWARD if end==sections.front() else Vector3.BACK
			var saved := surface
			var id := start_panel(l,r,normal)
			var height: Vector3 = Vector3.UP*(end.left[21].y+.02)
			if covered and decks.has(Vector3i(id.x,level+1,id.z)):
				height = Vector3.UP*(DECK_HEIGHT-.3)
			var inset := normal*.09
			quad(l,r,r+height,l+height,PAINT)
			quad(l-inset,r-inset,r+height-inset,l+height-inset,OAK)
			quad(l+height,r+height,r+height-inset,l+height-inset,BRASS)
			for f in [.12,.86]:
				beam_between(l+height*f+normal*.03,r+height*f+normal*.03,.045,BRASS)
			panel_shapes[id].append([l,r,l+height,r+height,l-inset,r-inset,l+height-inset,r+height-inset])
			surface = saved
	if level==0:
		detail()
	for id in panels:
		var builder: SurfaceTool = panels[id]
		builder.generate_normals()
		panels[id] = builder.commit()
	surface.generate_normals()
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
	sections.append(s)

func band(k: int) -> Color:
	if k<7: return Color("50251e").lightened(.025*(k%2))
	if k<12: return OAK.darkened(.09*(k%2))
	return [TAR,TAR,BRASS,TAR,PAINT,TAR,BRASS,TAR,OAK,BRASS,TAR,OAK,TAR][k-12]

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
		panel_shapes[id] = []
		panel_lengths[id] = 0.
	panel_lengths[id] += a.distance_to(b)
	surface = panels[id]
	return id

func join_sections(a: Dictionary,b: Dictionary):
	var body := []
	var base := surface
	for line in ["left","right"]:
		var p: Array = a[line]
		var q: Array = b[line]
		var outward := Vector3.LEFT if line=="left" else Vector3.RIGHT
		if level==0:
			for k in 12:
				quad(p[k],p[k+1],q[k+1],q[k],band(k))
			for k in [0,4,8,12]:
				body.append(p[k])
				body.append(q[k])
			for k in [8,10]:
				beam_between(p[k]+outward*.018,q[k]+outward*.018,.027,TAR)
		else:
			var row := roundi((a.z+b.z)*.5/PITCH)
			var x: float = (a.mid+b.mid)*.5
			if deck_rows.has(row):
				x = deck_rows[row].x-PITCH*.5 if line=="left" else deck_rows[row].y+PITCH*.5
			var l := Vector3(x,-.025,a.z)
			var r := Vector3(x,-.025,b.z)
			var down := Vector3.DOWN*.34
			quad(p[12],q[12],r,l,OAK)
			quad(p[12],q[12],q[12]+down,p[12]+down,TAR)
			quad(p[12]+down,q[12]+down,r+down,l+down,OAK)
			shapes.append([p[12],q[12],l,r,p[12]+down,q[12]+down,l+down,r+down])
		var id := start_panel(p[12],q[12],outward)
		for k in range(12,p.size()-1):
			quad(p[k],p[k+1],q[k+1],q[k],band(k))
		var i := sections.find(b)
		if i%2==0 and i>=12:
			beam_between(q.back(),q[22],.04,TAR)
		if i%4==0 and i>=16 and i<sections.size()-7:
			var m: Vector3 = q[16].lerp(q[17],.52)+outward*.115
			var u: Vector3 = (q[16]-p[16]).normalized()*.31
			var v := Vector3.UP*.21
			quad(m-u-v,m+u-v,m+u+v,m-u+v,Color("160f10"))
			for dir in [-1,1]:
				beam_between(m-u+v*dir,m+u+v*dir,.042,BRASS)
				beam_between(m-v+u*dir,m+v+u*dir,.04,TAR)
		panel_shapes[id].append([p[12],q[12],p[21],q[21],p.back(),q.back(),p[22],q[22]])
		if covered and deck_above.has(Vector2i(id.x,id.z)):
			var high_p := Vector3(p[12].x,DECK_HEIGHT-.3,p[12].z)
			var high_q := Vector3(q[12].x,DECK_HEIGHT-.3,q[12].z)
			var in_p := high_p-outward*.135
			var in_q := high_q-outward*.135
			quad(p[21],q[21],high_q,high_p,OAK)
			quad(p[22],q[22],in_q,in_p,TAR)
			for y in [1.64,DECK_HEIGHT-.48]:
				var l := Vector3(high_p.x,y,high_p.z)
				var r := Vector3(high_q.x,y,high_q.z)
				beam_between(l,r,.036,TAR)
			panel_shapes[id].append([p[21],q[21],p[22],q[22],high_p,high_q,in_p,in_q])
		surface = base
	if level==0:
		shapes.append(body)
		for line in [a.left,a.right]:
			for k in range(0,13,2):
				ground_points.append(line[k])
		quad(a.left[0],b.left[0],b.right[0],a.right[0],TAR)
		for i in 16:
			var p: Vector3 = a.left[12].lerp(a.right[12],i/16.)
			var q: Vector3 = b.left[12].lerp(b.right[12],i/16.)
			quad(p,a.left[12].lerp(a.right[12],(i+1)/16.),b.left[12].lerp(b.right[12],(i+1)/16.),q,Color("c18550").darkened(.07*(i%3)))
	var half: float = (a.half+b.half)*.5
	var d: float = (a.depth+b.depth)*.5
	var area: float = half*(b.z-a.z)
	for side in [-1,1]:
		var pos := Vector3((a.mid+b.mid)*.5+side*half*.53,-d,(a.z+b.z)*.5)
		samples.append([pos,area,d])
		volume += area*d
		centroid += pos*area*d

func quad(a: Vector3,b: Vector3,c: Vector3,d: Vector3,color: Color):
	surface.set_color(color)
	for v in [a,b,c,a,c,d]:
		surface.add_vertex(v)

func beam_between(a: Vector3,b: Vector3,r: float,color: Color):
	var axis := (b-a).normalized()
	var u := axis.cross(Vector3.UP if absf(axis.y)<.98 else Vector3.RIGHT).normalized()*r
	for i in 6:
		var p := u.rotated(axis,i*PI/3.)
		var q := u.rotated(axis,(i+1)*PI/3.)
		quad(a+p,b+p,b+q,a+q,color)

func detail():
	var start: Dictionary = sections.front()
	var tip := Vector3(start.mid,1.28,start.z)
	var length := clampf(depth*1.85,1.7,6.)
	var pole := tip+Vector3(0,length*.37,-length)
	bowsprit_tip = pole
	beam_between(tip+Vector3(0,-.6,1.7),pole,.115,TAR)
	for i in 5:
		var p := tip.lerp(pole,.12+.19*i)
		beam_between(p,p+(pole-tip).normalized()*.09,.135,BRASS)
	beam_between(pole,tip-Vector3.UP*1.42,.033,TAR)
	beam_between(tip-Vector3.UP*1.68,tip+Vector3.UP*.32,.12,BRASS)
	var aft: Dictionary = sections.back()
	stern_point = Vector3(aft.mid,1.47,aft.z+.24)
	for line in [aft.left,aft.right]:
		for k in range(0,13,2):
			ground_points.append(line[k])

# Check straight stays against the envelope swept as the yards brace 60°
# either way. A line behind the rotating yard cannot touch its canvas.
func clear_stay(a: Vector3,b: Vector3,masts: Array) -> bool:
	var steps := maxi(1,ceili(a.distance_to(b)/.15))
	for mast in masts:
		for i in steps+1:
			var p: Vector3 = (a.lerp(b,float(i)/steps)-mast.foot)/mast.scale
			if p.y<2.88 or p.y>8.12 or p.x*p.x+p.z*p.z>13.7:
				continue
			var sweep := absf(p.x)*.867
			if p.z*.5-sweep>=.025:
				continue
			# Clearance for the forward belly of the cloth, including its
			# thickness. The sail narrows to its yard near the masthead.
			var billow := .32+minf(.8,maxf(0.,8.08-p.y)*.51)
			if p.z*.5+sweep > -billow:
				return false
	return true

func standing_rigging(masts: Array,fore_anchor: Vector3) -> ArrayMesh:
	surface = SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rope := Color("42291d")
	var stern: Dictionary = sections.back()
	var last := fore_anchor
	masts.sort_custom(func(a,b): return a.foot.z<b.foot.z)
	for mast in masts:
		var foot: Vector3 = mast.foot
		var size: float = mast.scale
		var peak := foot+Vector3.UP*8.85*size
		if clear_stay(last,peak,masts):
			beam_between(last,peak,.031,rope)
		last = peak
		var nearest: Dictionary = sections[0]
		for s in sections:
			if absf(s.z-foot.z-size)<absf(nearest.z-foot.z-size):
				nearest = s
		for side in ["left","right"]:
			var base: Vector3 = nearest[side][21]+Vector3.UP*level*DECK_HEIGHT
			var left := base+Vector3.FORWARD*.68
			var right := base+Vector3.BACK*.68
			var head := peak+Vector3(0,-1.35,.15)*size
			var end := head
			# A short aft spreader leads the shrouds under the sail on
			# broad hulls where a straight run would pierce the canvas.
			if not clear_stay(left,head,masts) or not clear_stay(right,head,masts):
				end = foot+Vector3(-.62 if side=="left" else .62,2.55,1.28)*size
				if not clear_stay(end,head,masts) or not clear_stay(left,end,masts) or not clear_stay(right,end,masts):
					continue
				beam_between(foot+Vector3.UP*2.55*size,end,.06,OAK)
				beam_between(end,head,.032,rope)
			for j in 3:
				beam_between(left.lerp(right,j*.5),end,.025,rope)
			var rungs := clampi(int(base.distance_to(end)/.6),2,18)
			for j in rungs:
				var t := (j+.6)*.76/rungs
				beam_between(left.lerp(end,t),right.lerp(end,t),.016,rope)
		var flag := Color("9c2921")
		var corner := peak+Vector3.BACK*1.8*size
		quad(peak,peak-Vector3.UP*.52*size,corner-Vector3.UP*.23*size,corner,flag)
	for side in ["left","right"]:
		var tie: Vector3 = stern[side][21]+Vector3.UP*level*DECK_HEIGHT
		if clear_stay(last,tie,masts):
			beam_between(last,tie,.027,rope)
	surface.generate_normals()
	return surface.commit()
