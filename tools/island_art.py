"""Generate the island Blender library, foliage GLB and terrain-adaptive rock forms."""
import bpy
import bmesh
import json
from math import sin, cos, pi, tau
from mathutils import Vector as V
from pathlib import Path
from random import Random

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / 'art/island'
DEST.mkdir(exist_ok=True,parents=True)
(ROOT/'build').mkdir(exist_ok=True)
(ROOT/'build/.gdignore').touch()
old = bpy.context.window.scene
scene = bpy.data.scenes.new("Windward")
bpy.context.window.scene = scene
verts, faces, styles, library = [], [], [], []
rng = Random(1715)
up = V((0,1,0))
origin = V((0,0,0))
bark, palm, cut, husk = .04,.14,.24,.34


def radial(angle):
    return V((cos(angle),0,sin(angle)))


def color(code, value=1.):
    rgb = bytes.fromhex(code)
    return tuple((c/255)**2.2*value for c in rgb)


def surface(ids, uv, tint, tag, smooth=True):
    faces.append(ids)
    styles.append((uv, tint, tag, smooth))


def finish(name, pivot=origin, solid=False):
    mesh = bpy.data.meshes.new(name)
    local = [v-pivot for v in verts]
    mesh.from_pydata([(v.x,-v.z,v.y) for v in local],[],faces)
    mesh.update()
    check = bmesh.new()
    check.from_mesh(mesh)
    if any(f.calc_area()<1e-10 for f in check.faces):
        raise ValueError(name+' degenerate face')
    if solid and any(not e.is_manifold or not e.is_contiguous for e in check.edges):
        raise ValueError(name+' open shell')
    check.free()
    uv = mesh.uv_layers.new(name="Surface")
    tint = mesh.color_attributes.new(name="Pigment",type="FLOAT_COLOR",domain="CORNER")
    for poly,(coords,rgb,tag,smooth) in zip(mesh.polygons,styles):
        poly.use_smooth = smooth
        for i,(loop,xy) in enumerate(zip(poly.loop_indices,coords)):
            uv.data[loop].uv = (xy[0],1-xy[1])
            tint.data[loop].color = (*rgb,tag[i] if isinstance(tag,list) else tag)
    mesh.update()
    obj = bpy.data.objects.new(name,mesh)
    scene.collection.objects.link(obj)
    library.append(obj)
    verts.clear()
    faces.clear()
    styles.clear()
    return obj


def stem(path, radii, sides=8, tag=bark, wood='987651', vertical=False, phase=0.):
    # Transport a radial frame along a taper. Vertical sections preserve
    # the exact common cut ring at the base of the fellable part.
    begin = len(verts)
    u = radial(phase)
    arc = 0.
    for j,(p,r) in enumerate(zip(path,radii)):
        axis = up if vertical else (path[min(j+1,len(path)-1)]-path[max(0,j-1)]).normalized()
        if abs(u.dot(axis))>.98:
            u = up if abs(axis.y)<.8 else radial(1.)
        u = (u-axis*u.dot(axis)).normalized()
        v = axis.cross(u)
        for i in range(sides):
            a = tau*i/sides
            verts.append(p+(cos(a)*u+sin(a)*v)*r*(1+.042*sin(3*a+.3)))
        if not j:
            continue
        base = begin+(j-1)*sides
        nxt = arc+(path[j]-path[j-1]).length
        for i in range(sides):
            a,b = base+i,base+(i+1)%sides
            left,right = i/sides,(i+1)/sides
            surface([a,b,b+sides,a+sides],[(left,arc),(right,arc),(right,nxt),(left,nxt)],
                    color(wood, .97+.05*cos(tau*left*3)),tag)
        arc = nxt
    for start,reverse in [(begin,True),(len(verts)-sides,False)]:
        ids = list(range(sides))
        if reverse:
            ids.reverse()
        surface([start+i for i in ids],[(.5+.5*cos(tau*i/sides),.5+.5*sin(tau*i/sides)) for i in ids],
                color('c49865' if tag!=husk else wood),cut if tag!=husk else tag,False)


def leaf(base,direction,length,width,lift,fall,tile,hue,wind,steps,roll=0.,fold=.15):
    # Deliberately two-sided cards, folded along a continuous midrib.
    side = direction.cross(up)
    cross = side*cos(roll)+up*sin(roll)
    begin = len(verts)
    offset = rng.uniform(-.11,.11)
    for j in range(steps+1):
        t = j/steps
        center = base+direction*length*t+up*(lift*t-fall*t*t)+side*(offset*t*t*length)
        for k in (-1,0,1):
            verts.append(center+width*(cross*k-up*abs(k)*fold))
        if not j:
            continue
        for k in range(2):
            a = begin+(j-1)*3+k
            uv = [((tile%2+.004+.496*x)/2,(tile//2+.004+.992*y/steps)/2)
                  for x,y in [(k,j-1),(k+1,j-1),(k+1,j),(k,j)]]
            strength = [.45+.54*wind*(row/steps)**1.55 for row in (j-1,j-1,j,j)]
            surface([a,a+1,a+4,a+3],uv,color(hue,.62+.42*t),strength)


def make_palm(index, height, lean, whole):
    rng.seed(808+index)
    name = 'Palm'+str(index)
    foot = V((0,.84,0))
    lower = [up*-.38,up*.29,up*.44,foot]
    widths = [.43,.395,.32,.274]
    if not whole:
        stem(lower,widths,12,palm,'a78967',vertical=True)
    for i in range(7):
        d = radial(i*tau/7)
        stem([up*.48+d*.17,up*.24+d*.41,d*.57-up*.14],[.111,.085,.045],5,palm)
    if not whole:
        finish(name+'Stump',solid=True)
    path = [foot]
    radii = [.274]
    for i in range(1,14):
        t = i/13
        path.append(foot+V((lean*(.55*t+.45*(1-cos(pi*t))),t*(height-foot.y),.41*sin(t*pi))))
        radii.append(.265-.108*t+.013*sin(t*9.))
    if whole:
        path, radii = lower[:-1]+path, widths[:-1]+radii
    stem(path,radii,12,palm,'a78967',True)
    top = path[-1]
    stem([top-up*.36,top,top+up*.29],[.16,.33,.18],10,palm,'785934')
    for i in range(5):
        d = radial(i*2.4)
        p = top+d*.32-up*.25
        stem([p-up*.19,p-up*.075,p+up*.108,p+up*.21],[.046,.131,.139,.044],7,husk,'988330',True)
    for i in range(23):
        t = i/22
        d = radial(i*2.4+rng.uniform(-.19,.19))
        length = (3.04+1.02*sin(pi*t)-1.35*t**4)*rng.uniform(.87,1.09)
        lift = 1.09+4.08*t
        fall = 3.12-.79*t
        p = top+up*(.28*t)
        # Solid petioles start inside the crown.
        stem([p,p+d*.23*length+up*(lift*.23-fall*.23**2)],[.058,.024],5,husk,'7b8b32')
        hues = ['8c7635','88702f','6e772d'] if i<3 else ['518b35','699b36','487c32','83a943','50833a']
        leaf(p,d,length,.64+.16*sin(pi*t),lift,fall,0,rng.choice(hues),.85,7,
             rng.uniform(-.34,.34),.29)
    finish(name+'Whole' if whole else name+'Top',origin if whole else foot)


def make_canopy(index,height,whole):
    rng.seed(1880+index)
    name = 'Grape'+str(index)
    foot = up*1.12
    lower = [-up*.43,up*.51,up*.83,foot]
    widths = [.54,.508,.38,.323]
    if not whole:
        stem(lower,widths,11,vertical=True)
    for j in range(6):
        d = radial(j*tau/6+.1)
        stem([up*1.01+d*.17,up*.55+d*.56,d*.983-up*.26],[.154,.19,.073],6)
    if not whole:
        finish(name+'Stump',solid=True)
    bend = radial(1.4*index)
    fork = foot+bend*.19+up*1.26
    crown = up*height-bend*.32
    path = [foot,fork,fork+up*1.43-bend*.27,crown]
    radii = [.323,.248,.145,.059]
    if whole:
        path, radii = lower[:-1]+path, widths[:-1]+radii
    stem(path,radii,11,vertical=True)
    for i in range(8):
        d = radial(2.4*i+.42*index)
        t = i/8
        elbow = fork+up*1.43-bend*.27
        f = t*.72*(height-fork.y)
        root = fork.lerp(elbow,f/1.43) if f<1.43 else elbow.lerp(crown,(f-1.43)/(height-elbow.y))
        end = up*(height-1.84+t*2.42)+d*(2.24-1.12*t)+bend*.31
        joint = root.lerp(end,.56)+d*.35-up*.185
        stem([root,joint,end],[.151-.059*t,.095,.043],7)
        for j in (-1,1):
            twig = end-up*.35+d.cross(up)*j*.82
            stem([joint,twig],[.065,.023],5)
            leaf(twig,d.cross(up)*j,1.27,.82,.8,1.,1,'537c36',.48,2)
        # Layering long branches, upward sprays and hanging tips gives
        # each bough a crown with gaps through to the sky.
        for j in range(11):
            axis = radial(j*2.4+i*.44)
            pos = end.lerp(joint,.12)
            reach = rng.uniform(1.25,2.28)
            lift = rng.uniform(.32,1.34) if j<7 else rng.uniform(1.45,2.48)
            tint = rng.choice(['3c722f','527f32','447431','5c913d'] if i<4 else
                              ['589442','669735','7ca537','497f35'])
            leaf(pos,axis,reach,reach*.61,lift,.98,1,tint,.58,2,rng.uniform(-.7,.7),.23)
    finish(name+'Whole' if whole else name+'Top',origin if whole else foot)


def understory(i):
    rng.seed(1700+i)
    for j in range(14 if i<2 else 10):
        t = j/14
        d = radial(2.4*j)
        src = up*.12+d*.044
        if i==2:
            p = src+d*.42+up*(.48+.23*sin(j))
            stem([src,p],[.038,.014],5)
            for k in range(3):
                leaf(p,radial(2.4*k+j),.83,.49,.86,.48,1,
                     rng.choice(['779533','548338','466c31']),.34,2,.41*sin(k+j))
        else:
            reach = rng.uniform(.85,1.56)*(1-.53*t*t)
            leaf(src,d,reach,.32 if i==1 else .375,1.26+t,.97 if i==0 else .84,
                 [2,3][i],rng.choice(['48893d','88ae40','579832','3d853c']),.36,4,.35*sin(j),.24)
    finish(['Fern','Plantain','Thicket'][i])


def grass():
    for i in range(24):
        d = radial(2.4*i)
        s = d.cross(up)*rng.uniform(.015,.038)
        start = d*rng.uniform(.02,.26)
        tip = start+up*rng.uniform(.31,.74)+d*rng.uniform(.1,.46)
        mid = start.lerp(tip,.64)+up*.09
        k = len(verts)
        verts.extend([start-s,start+s,mid+s*.65,mid-s*.65,tip])
        tint = color(rng.choice(['7e9734','91a840','bbc25b','c1a751']))
        surface([k,k+1,k+2,k+3],[(0,0),(1,0),(1,.6),(0,.6)],tint,[.36,.36,.38,.38])
        surface([k+3,k+2,k+4],[(0,.6),(1,.6),(.5,1)],tint,[.38,.38,.41])
    finish('Dune')


for i,(h,bend) in enumerate([(8.,1.54),(6.48,2.06),(9.33,.57)]):
    for whole in [False,True]:
        make_palm(i,h,bend,whole)
for whole in [False,True]:
    make_canopy(0,5.72,whole)
    make_canopy(1,6.73,whole)
for i in range(3):
    understory(i)
grass()
stem([V((-.36,0,0)),V((-.11,.015,-.032)),V((.12,.0,.014)),V((.36,.014,0))],
     [.037,.039,.029,.022],8)
stem([V((-.13,.012,-.03)),V((-.02,.058,-.114)),V((.103,.076,-.18))],[.025,.018,.012],7)
finish('Driftwood',solid=True)


# Rings in angular order allow the terrain worker to sink each skirt independently.
forms = []
# Storm-worn cobbles and jointed headlands. Intersect radial rays with
# tilted fracture planes, then cut recesses only along selected joints.
for k in range(16):
    cliff = k>=8
    n = 24 if cliff else 14
    rng.seed(3641+k)
    planes = []
    sides = rng.randint(5,8)
    for j in range(sides):
        angle = tau*(j+rng.uniform(-.22,.22))/sides
        planes.append((radial(angle),rng.uniform(.76,.99),rng.uniform(-.22,.07)))
    if cliff:
        profile = [(.97,-1), (1,-.65), (.92,-.23), (.93,.08), (1,.34),
                   (1,.68), (.96,.82), (.85,.93), (.55,1.)]
    else:
        profile = [(.74,-1),(.94,-.24),(1,.12),(.94,.43),(.79,.71),(.53,.91),(.28,.99)]
    phase = rng.uniform(0,tau)
    rays = [radial(tau*(i+rng.uniform(-.15,.15))/n) for i in range(n)]
    for row,(radius,h) in enumerate(profile):
        for i,d in enumerate(rays):
            theta = tau*i/n+phase
            r = min((offset+tilt*max(h,0))/max(.01,d.dot(normal)) for normal,offset,tilt in planes)
            if cliff:
                joint = max(0,cos(theta*3+.39*h))**14
                shelf = max(0,cos(theta*2+.7))**3
                split = max(0,cos(theta*5-.33*h))**16
                r *= 1.-.26*joint-.12*split-.21*shelf*max(0,h)
                r *= 1+.036*sin(4*theta+3*h)+rng.uniform(-.02,.02)
                crown = .14*sin(theta)+.08*cos(3*theta)-.26*joint-.22*shelf
            else:
                r = .53*r+.47+.042*sin(theta*3)+.022*cos(theta*5+3*h)
                crown = .21*cos(theta)+.083*sin(theta*3)
            v = d*min(1.25,radius*r)
            v.y = h+max(0,h)*crown*min(1.,radius*1.4)
            verts.append(v)
    base = len(verts)
    verts.extend([-up,up*1.04])
    def triangle(a,b,c):
        surface([c,b,a],[(0,0),(1,0),(0,1)],(.89,.96,0),1,False)
    for i in range(n):
        j = (i+1)%n
        for row in range(len(profile)-1):
            a,b = row*n+i,row*n+j
            triangle(a,b,a+n)
            triangle(b,b+n,a+n)
        triangle(base,j,i)
        triangle(base+1,base-n+i,base-n+j)
    obj = finish(('Cliff' if cliff else 'Stone')+str(k%8),solid=True)
    forms.append([[round(x,5) for x in (p.co.x,p.co.z,-p.co.y)] for p in obj.data.vertices])
    if k==0:
        for x,y,z in forms[0]:
            verts.append(V((x*.17,y*.107,z*.144)))
        for f in obj.data.polygons:
            triangle(*reversed(f.vertices[:]))
        finish('Pebble',solid=True)
(DEST/'stone_forms.json').write_text(json.dumps(forms,separators=(',',':'))+'\n')
bpy.context.view_layer.update()
for obj in library:
    obj.select_set(not obj.name.startswith(('Cliff','Stone')))
bpy.ops.export_scene.gltf(filepath=str(DEST/'windward.glb'),export_format='GLB',
    use_selection=True,use_active_scene=True,export_materials='NONE',
    export_vertex_color='ACTIVE',export_all_vertex_colors=True,export_normals=True,
    export_texcoords=True,export_yup=True)
slot = 0
for obj in library:
    if obj.name.endswith('Top'):
        obj.location = ((slot-1)%5*11,(slot-1)//5*11,.84 if obj.name.startswith('Palm') else 1.12)
    else:
        obj.location = (slot%5*11,slot//5*11,0)
        slot += 1
bpy.data.libraries.write(str(ROOT/'build/windward.blend'),{scene},fake_user=True,compress=True)
bpy.context.window.scene = old
for obj in library:
    mesh = obj.data
    bpy.data.objects.remove(obj,do_unlink=True)
    bpy.data.meshes.remove(mesh)
bpy.data.scenes.remove(scene)
