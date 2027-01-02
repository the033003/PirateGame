"""Blender 5.2 — rebuild the ship library in an isolated scene, in Godot metres."""
import bpy
import bmesh
from mathutils import Vector as V
from math import sin, cos, pi, tau, sqrt
from pathlib import Path
from random import Random

root = Path(__file__).resolve().parents[1]
(root/"build").mkdir(exist_ok=True)
(root/"build/.gdignore").touch()
rng = Random(1715)
X,Y,Z = V((1,0,0)),V((0,1,0)),V((0,0,1))
oak, dark, honey, tar = '875d40','50392c','ae845e','352c27'
iron = '464343'
rope, line, linen = 'a88861','695239','ded1b6'
vertices, faces, styles = [], [], []
objects = []
previous = bpy.context.window.scene
scene = bpy.data.scenes.new("Shipwright")
bpy.context.window.scene = scene


def finish(name):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata([(p.x,-p.z,p.y) for p in vertices], [], faces)
    mesh.update()
    # Parts may consist of several joined timbers, but every piece of
    # stock must enclose a volume, with its caps sharing the rim vertices.
    audit = bmesh.new()
    audit.from_mesh(mesh)
    defects = sum(not edge.is_manifold or not edge.is_contiguous for edge in audit.edges)
    slivers = sum(f.calc_area() < 1e-10 for f in audit.faces)
    audit.free()
    if defects or slivers:
        raise ValueError(f"{name}: {defects} open or misoriented edges, {slivers} degenerate faces")
    uv = mesh.uv_layers.new(name="Grain")
    col = mesh.color_attributes.new(name='Tint', type='FLOAT_COLOR', domain='CORNER')
    for poly, (tint, coords, smooth, kind) in zip(mesh.polygons, styles):
        poly.use_smooth = smooth
        rgba = tuple((i/255)**2.2 for i in bytes.fromhex(tint))+(kind,)
        for idx, coord in zip(poly.loop_indices, coords):
            uv.data[idx].uv = (coord[0],-coord[1])
            col.data[idx].color = rgba
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(obj)
    objects.append(obj)
    print(name, sum(len(f)-2 for f in faces), "triangles")
    vertices.clear()
    faces.clear()
    styles.clear()


def face(ids, color, coords=None, smooth=False, kind=None):
    # Alpha is a material ID (oak, metal, sailcloth, hemp).
    if kind is None:
        kind = .75 if color == iron else .25 if color in (rope,line) else 1.
    if coords is None:
        coords = [(0,0),(.1,0),(.1,.1),(0,.1)][:len(ids)]
    faces.append(ids)
    styles.append((color,coords,smooth,kind))


def frame(a,b):
    w = (b-a).normalized()
    u = w.cross(Y if abs(w.y)<.98 else Z).normalized()
    return u,w.cross(u),w


def profile(a,b,rows,c,n=16,section=None,caps=True):
    # Rows are (distance along the spine, radius). Share loops for smooth turning.
    a,b = V(a),V(b)
    u,v,w = frame(a,b)
    rounded = section is None
    if rounded:
        section = [(cos(tau*i/n),sin(tau*i/n)) for i in range(n)]
    n = len(section)
    start = len(vertices)
    offset = rng.random()
    shift = rng.uniform(0,3.125)
    for j,(dist,r) in enumerate(rows):
        vertices.extend(a+w*dist+r*(u*x+v*y) for x,y in section)
        if not j:
            continue
        base = start+(j-1)*n
        for i in range(n):
            h = (i+1)%n
            lo,hi = rows[j-1][0]+shift,dist+shift
            s,t = i/n,(i+1)/n
            if not rounded:
                s,t = 0,(V(section[h])-V(section[i])).length
            elif c not in (rope,line):
                s,t = s*tau*r,t*tau*r
            face([base+i,base+h,base+h+n,base+i+n],c,
                 [(lo,offset+s),(lo,offset+t),(hi,offset+t),(hi,offset+s)],rounded)
    if caps:
        for first,flip in [(start,True),(len(vertices)-n,False)]:
            ids = list(range(first,first+n))
            if flip:
                ids.reverse()
            face(ids,c,[(vertices[i].dot(u),vertices[i].dot(v)) for i in ids])


def cord(path, radius, color, sides=7):
    """Sweep one closed rope, transporting the frame around gentle bends."""
    base = len(vertices)
    length = 0.
    u = frame(path[0],path[1])[0]
    for i,p in enumerate(path):
        tangent = (path[min(i+1,len(path)-1)]-path[max(i-1,0)]).normalized()
        u = (u-tangent*u.dot(tangent)).normalized()
        v = tangent.cross(u)
        vertices.extend(p+radius*(u*cos(tau*j/sides)+v*sin(tau*j/sides)) for j in range(sides))
        if i:
            start = base+(i-1)*sides
            end = length+(p-path[i-1]).length
            for j in range(sides):
                a,b = j/sides,(j+1)/sides
                k = (j+1)%sides
                face([start+j,start+k,start+k+sides,start+j+sides],color,
                     [(length,a),(length,b),(end,b),(end,a)],True)
            length = end
    for first,step in [(base+sides-1,-1),(len(vertices)-sides,1)]:
        face([first+j*step for j in range(sides)],color,
             [(radius*cos(tau*j/sides),radius*sin(tau*j/sides)) for j in range(sides)])


def rod(a,b,r,c,n=12,end=None):
    profile(a,b,[(0,r),((V(a)-V(b)).length,r if end is None else end)],c,n)


def timber(a,b,width,depth,c,bevel=.012):
    x,y = width/2,depth/2
    d = (V(a)-V(b)).length
    e = min(bevel,x*.44,y*.44,d*.25)
    shape = [(x-e,y),(-x+e,y),(-x,y-e),(-x,-y+e),(-x+e,-y),(x-e,-y),(x,-y+e),(x,y-e)]
    r = 1-e/min(x,y)
    profile(a,b,[(0,r),(e,1),(d-e,1),(d,r)],c,section=shape)


def box(p,size,c,e=.012):
    p = V(p)
    axis = (X,Y,Z)[max(range(3),key=lambda i:size[i])]
    u,v,_ = frame(V((0,0,0)),axis)
    half = axis*(axis.dot(V(size))*.5)
    timber(p-half,p+half,abs(u.dot(V(size))),abs(v.dot(V(size))),c,e)


def ring(center,axis,r,t,c,n=24,m=6):
    p = V(center)
    u,v,w = frame(p,p+axis)
    start = len(vertices)
    for i in range(n):
        radial = u*cos(tau*i/n)+v*sin(tau*i/n)
        for j in range(m):
            vertices.append(p+radial*(r+t*cos(tau*j/m))+w*t*sin(tau*j/m))
    for i in range(n):
        for j in range(m):
            ij = [(i,j),(i+1,j),(i+1,j+1),(i,j+1)]
            face([start+(a%n)*m+b%m for a,b in ij],c,
                 [(a/n*tau*r,b/m) for a,b in ij],True)


def pin(p,axis=Y,r=.019,c=iron):
    p = V(p)
    rod(p-.005*axis,p+.008*axis,r,c,8,r*.78)


# Caulked planks, dark seams, countersunk trunnels and transverse beams.
box((0,-.175,0),(2.596,.051,2.596),tar)
for i,c in enumerate(('b8926d','ae8866','b68e69','b18a66','bb9772','b58f6d','ae8664','b99370')):
    x = (i-3.5)*.325
    start = len(faces)
    box((x,-.088,0),(.318,.176,2.597),c,.006)
    # Match the lofted deck grain at the footprint boundary, including
    # the glTF V flip. Vary the cut of timber across the eight boards.
    for j in range(start,len(faces)):
        ids = faces[j]
        if all(vertices[k].y > -.007 for k in ids):
            uv = [(vertices[k].z+1.37*i,-vertices[k].x-.73*i) for k in ids]
            styles[j] = (c,uv,False,1.)
    for side in [-1,1]:
        for dx in [-.091,.091]:
            pin((x+dx,0,side*(1.15+.023*dx/.091)),Y,.012,'70533b')
for z in (-1.13,0,1.13):
    box((0,-.296,z),(2.598,.205,.213),dark)
finish("Deck")

for i in range(8):
    z = -1.185-.085*sin(pi*i/7)
    box((0,-.26+.235*i,z),(2.599,.234,.16),[dark,oak,'926849',dark,'896142','93694a',oak,dark][i],.008)
    for x in (-1.16,0,1.16):
        pin((x,-.26+.235*i,z-.08),-Z,.022,iron)
for x in (-1.16,0,1.16):
    box((x,.54,-1.076),(.15,1.82,.17),dark)
    for y in (.15,1.26):
        box((x,y,-1.076),(.171,.08,.192),iron)
box((0,.455,-1.341),(2.598,.124,.093),tar)
box((0,1.459,-1.185),(2.598,.105,.32),honey,.018)
finish("Bulwark")

box((0,.075,0),(.44,.15,.44),dark)
box((0,2.708,0),(.46,.184,.46),dark)
box((0,1.39,0),(.242,2.73,.242),oak,.021)
for y in (.19,2.578):
    box((0,y,0),(.258,.094,.258),iron,.014)
for s in [-1,1]:
    timber((0,2.29,0),(.43*s,2.74,0),.135,.115,dark)
    pin((s*.24,2.53,.068),Z)
finish("Pillar")

for i in range(16):
    z = 2.16-(i+.5)*3.46/16
    y = (i+1)*.2
    box((0,y-.052,z),(1.68,.104,.239),honey if i%3 else '997451')
    box((0,y-.063,z+.114),(1.65,.032,.02),dark,.004)
    for s in [-1,1]:
        pin((.729*s,y,z),Y,.017)
for s in [-1,1]:
    a,b = V((.721*s,-.096,2.137)),V((.721*s,3.084,-1.304))
    timber(a,b,.155,.193,dark)
    for t in (.035,.49,.963):
        foot = a.lerp(b,t)
        timber(foot,foot+Y*1.1,.089,.089,dark)
        pin(foot+X*s*.079,X*s,.019)
    timber(a+Y*1.08,b+Y*1.08,.118,.106,oak,.023)
finish("Companionway")

for x in (-1.195,-.399,.399,1.195):
    box((x,.447,-1.2),(.114,.894,.127),dark)
    for h in (.372,.825):
        pin((x,h,-1.138),Z,.015)
for h,w,d,c in ((.372,.09,.105,oak),(.893,.128,.183,oak)):
    box((0,h,-1.2),(2.598,w,d),c,.014)
    if h>.8:
        for x in (-1.195,-.399,.399,1.195):
            pin((x,h+w/2,-1.2),Y,.013,dark)
finish("Rail")


# Tapered spar and yard with wooldings, parrel, blocks, halyards and footropes.
profile((0,0,0),Y,[(0,.198),(.36,.198),(.46,.171),(7.94,.122),(8.84,.091),(9,.073)],oak,24)
for s in [-1,1]:
    box((s*.213,.147,0),(.133,.294,.475),dark)
    for z in [-.157,.157]:
        pin((s*.216,.294,z),Y,.027,iron)
    rod((0,8,-.145),(s*3.82,8,-.145),.119,dark,16,.061)
    rod((0,8.8,0),(s*3.54,8,-.145),.02,line,8)
    for x in (.46,2.85,3.55):
        r = .123-.014*x
        for i in [-1,0,1]:
            ring((s*(x+i*.034),8,-.145),X,r,.019,rope,12,5)
    cord([V((s*(.21+3.31*t/16),7.97-.53*sin(pi*t/16),-.145+.16*sin(pi*t/16)))
          for t in range(17)],.018,line)
    rod((s*3.68,8,-.145),(s*3.79,8,-.145),.076,iron)
    box((s*.37,7.81,-.079),(.16,.285,.16),honey,.035)
    pin((s*.37,7.81,.002),Z,.04,iron)
for h in (.39,2.55,5.64,7.63,8.66):
    r = .174-min(h,7.94)*.0064-max(0,h-7.94)*.033
    rod(Y*(h-.071),Y*(h+.071),r,iron,18)
    for i in range(4):
        ring(Y*(h+.113+i*.032),Y,r-.002,.018,line,16,5)
profile((0,8.89,0),Y,[(0,.1),(.045,.158),(.104,.158),(.135,.074)],dark,18)
finish("Mast")

# Eight turned handles, king spoke binding, laminated rim and steering drum.
for s in [-1,1]:
    box((0,.083,s*.165),(.854,.166,.292),dark)
    timber((s*.33,.119,.06),(0,.614,.06),.135,.13,oak)
    pin((s*.314,.167,s*.165),Y,.036,iron)
box((0,.697,0),(.295,1.25,.298),oak)
for h in (.23,.75,1.24):
    box((0,h,0),(.324,.08,.316),iron)
    pin((0,h,.159),Z,.025,iron)
hub = V((0,1.22,.245))
rod(hub-Z*.77,hub+Z*.129,.149,dark,28)
for i in range(8):
    ring(hub-Z*(.454+i*.036),Z,.155,.019,rope,20)
for t in (-.765,-.418,.12):
    rod(hub+Z*t,hub+Z*(t+.044),.17,iron,24)
rod(hub+Z*.16,hub+Z*.18,.116,iron,24)
pin(hub+Z*.18,Z,.051,iron)
for i in range(8):
    a = tau*i/8
    d = X*sin(a)+Y*cos(a)
    profile(hub,hub+d,[(.115,.052),(.202,.048),(.226,.035),(.295,.047),(.34,.041),
        (.373,.026),(.443,.04),(.536,.041),(.57,.05),(.603,.034),(.686,.046),
        (.728,.037),(.741,.021)],'765034',12)
    pin(hub+d*.481+Z*.056,Z,.016,iron)
    if not i:
        for j in range(4):
            ring(hub+d*(.605+j*.019),d,.042,.009,rope,12,5)
ring(hub,Z,.482,.061,oak,64,12)
# Iron dogs where the curved rim segments meet.
for i in range(8):
    a = tau*(i+.5)/8
    d = X*sin(a)+Y*cos(a)
    pin(hub+d*.482+Z*.058,Z,.012,dark)
finish("Helm")

for i in range(6):
    x = (i-2.5)*.175
    for z in (-.53,.53):
        box((x,.55,z),(.171,.978,.064),honey if i%3 else '9b7350',.006)
    for side in [-1,1]:
        box((side*.535,.55,x),(.064,.978,.171),oak,.006)
        box((x,.55+side*.492,0),(.171,.068,1.067),honey,.006)
for s in [-1,1]:
    for t in [-1,1]:
        box((s*.514,.55,t*.526),(.155,1.09,.147),dark)
        y = .55+t*.475
        box((0,y,s*.558),(1.18,.131,.079),oak)
        box((s*.557,y,0),(.079,.131,1.039),oak)
        box((s*.414,.55+t*.536,0),(.083,.027,1.186),iron,.004)
        box((s*.414,.55,t*.574),(.083,1.08,.052),iron,.005)
        for h in (.087,1.013):
            pin((s*.414,h,t*.6),Z*t,.022,iron)
    timber((-.385,.14,s*.56),(.385,.96,s*.56),.098,.048,oak)
    ring((s*.605,.631,0),X,.098,.016,iron,16)
    box((s*.585,.728,0),(.069,.095,.21),iron)
finish("Cargo")

def knot(i,j):
    # Tension at the top, slack between the side lines and a small belly.
    t = j/12
    x = (i-3)*.22
    droop = .064*(1-(x/.66)**2)*(.55+.45*sin(pi*t))
    return V((x*(1-.045*sin(pi*t)), -j*.25-droop, .085*sin(pi*t)+.013*sin(t*8+i)))

for i in range(7):
    cord([knot(i,j) for j in range(13)],.028 if i in (0,6) else .017,line)
    for j in range(13):
        p = knot(i,j)
        # A pair of crossed turns around each junction.
        rod(p-Y*.031-Z*.011,p+Y*.031+Z*.011,.034,rope,7)
        if i in (0,6):
            ring(p,Y,.031,.012,line,8,5)
for j in range(13):
    cord([knot(i,j)+Z*.012 for i in range(7)],.025 if j in (0,12) else .018,rope)
for side in [-1,1]:
    ring((side*.66,.026,0),Z,.064,.015,iron,16)
    for j in range(3):
        ring((side*(.593-.031*j),-.006,.012),X,.029,.016,line,9,4)
finish("BoardingNet")

# Panel seams, broadseam belly, scalloped foot and reef bands. The cut is
# anchored to the yard at Y=8; Godot scales this mesh when furling.
def cloth(u,v):
    hem = (1-u*u)
    x = u*(3.52-.67*v+.085*sin(pi*v))
    y = 7.945-4.984*v+.33*hem*v**4
    z = -.221-sin(pi*v)*(.32+.81*hem)+.026*sin(11*pi*u+.72*sin(v*6))*(.44+.56*v)
    return V((x,y,z))


# An unbroken double skin with a sewn perimeter. Keep one indexed grid
# across panel boundaries so the edges cannot separate when furled.
cuts = [0,.014,.287,.302,.53,.545,.983,1]
rows = []
bands = []
for j,(t,b) in enumerate(zip(cuts,cuts[1:])):
    count = max(1,round((b-t)*24))
    for k in range(count):
        rows.append(t+(b-t)*k/count)
        bands.append(j)
rows.append(1.)
base = len(vertices)
width = 43
layer = width*len(rows)
for sign in (-1,1):
    for v in rows:
        for i in range(width):
            vertices.append(cloth(i/21-1,v)+sign*.004*Z)
for j,band in enumerate(bands):
    for i in range(width-1):
        panel = [linen,'d9ccb0','e1d4b8','dbceb3'][i//3%4]
        col = panel if band%2 else 'cbbda0'
        a = base+j*width+i
        ids = [a,a+1,a+width+1,a+width]
        uv = [((k%width/21-1)*3.4,rows[k//width]*5) for k in [q-base for q in ids]]
        face(ids,col,uv,True,.5)
        face([q+layer for q in reversed(ids)],col,uv[::-1],True,.5)
        for k,edge in enumerate((j==0,i==width-2,j==len(bands)-1,i==0)):
            if edge:
                l,r = ids[k],ids[(k+1)%4]
                face([r,l,l+layer,r+layer],col,kind=.5)

for i in range(14):
    u = -1+i/7
    for v in (.295,.538):
        p = cloth(u+.068,v)
        for s in [-1,1]:
            q = p+s*Z*.003
            rod(q,q+V((.039*sin(i),-.185,.065*s)),.009,rope,6)
    cord([cloth(u,v) for v in rows],.007,'b6a585',5)
    ring(cloth(u+.067,0)+Y*.05,X,.11,.014,line,10,5)
for s in [-1,1]:
    cord([cloth(s,v) for v in rows],.025,line)
    ring(cloth(s,1),Z,.084,.021,line,12)
cord([cloth(-1+i/21,1) for i in range(43)],.026,rope)
finish("Canvas")

# Output a reusable Blender library as well as the engine asset. Store objects
# separately so they remain editable, and leave the artist's scene untouched.
for obj in objects:
    obj.select_set(True)
bpy.context.view_layer.objects.active = objects[0]
bpy.ops.export_scene.gltf(filepath=str(root/"art/ship/shipwright.glb"),export_format='GLB',
    use_selection=True,use_active_scene=True,export_materials='NONE',export_vertex_color='ACTIVE',
    export_all_vertex_colors=True,export_normals=True,export_texcoords=True,export_yup=True)
for i,obj in enumerate(objects):
    obj.location = ((i%4)*9,(i//4)*6,0)
bpy.data.libraries.write(str(root/"build/shipwright.blend"),{scene},fake_user=True,compress=True)
bpy.context.window.scene = previous
bpy.data.scenes.remove(scene)
for obj in objects:
    mesh = obj.data
    bpy.data.objects.remove(obj,do_unlink=True)
    bpy.data.meshes.remove(mesh)
