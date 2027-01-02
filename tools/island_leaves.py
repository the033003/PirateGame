"""Draw the cutout foliage atlas from leaf outlines, midribs and branching veins."""
from math import sin, cos, pi
from pathlib import Path
from random import Random
from PIL import Image, ImageDraw

rng = Random(1703)
size = 2048
atlas = Image.new('RGBA',(size*2,size*2))
draw = ImageDraw.Draw(atlas)


def point(p):
    return (round((tile%2+p.real)*size),round((tile//2+p.imag)*size))


def tint(bright):
    return tuple(round(min(255,bright*c)) for c in (218,231,183))+(255,)


def stroke(a,b,w,value):
    draw.line([point(a),point(b)],tint(value),max(1,round(w*size)))


def blade(root,tip,half,curve,light,shape=.8,ribs=0):
    axis = tip-root
    cross = 1j*axis/abs(axis)
    spine = []
    sides = [[],[]]
    for i in range(33):
        t = i/32
        center = root+axis*t+cross*curve*sin(t*pi)
        spine.append(center)
        for j in range(2):
            width = half*sin(t*pi)**shape*(1.12-.24*t)
            sides[j].append(center+cross*width*(1-2*j)*rng.uniform(.975,1.025))
    for j,side in enumerate(sides):
        for i in range(32):
            draw.polygon([point(p) for p in [spine[i],side[i],side[i+1],spine[i+1]]],
                         tint(light*(.76+.28*i/32+.105*j)))
        for k in range(ribs):
            i = 4+int(22*k/ribs)
            stroke(spine[i],side[i+4],half*.013,light*1.11)
    draw.line([point(p) for p in spine],tint(light*1.24),max(1,int(size*half*.042)))


# Frond pairs follow a central rib. Torn tips break up the long silhouette.
tile = 0
for s in [-1,1]:
    for i in range(38):
        t = .058+.875*i/38
        width = .46*sin(t*pi)**.55*rng.uniform(.82,1.)
        if i in (6,29) or rng.random()<.065:
            width *= .62
        a = complex(.5,t+rng.uniform(-.006,.006))
        b = complex(.5+s*width,min(.986,t+.072+.095*sin(pi*t)+rng.uniform(-.02,.02)))
        blade(a,b,.0105+rng.random()*.007,s*.018,rng.uniform(.81,1.06),.52)
stroke(.5+0j,.5+.977j,.015,.97)
blade(.5+.85j,.5+.996j,.026,.003,1.15)

# Layered sea grape sprays. Each branch has terminal and opposing leaf pairs.
tile = 1
for col in [0,-1,1,-2,2]:
    a = .5+.02j
    b = complex(.5+col*.17,.805-abs(col)*.19)
    v = (b-a)/abs(b-a)
    stroke(a,b,.019,.55)
    for k in range(4):
        base = a+(b-a)*(.2+.19*k)
        for side in [-1,1]:
            axis = v*complex(.72,side*.8)
            length = min(.219, .15 if abs(col)==2 else .216)*rng.uniform(.82,1.)
            blade(base,base+axis*length,length*.389,.024*side,.79+.083*k+.046*side,.63,6)
    blade(b-v*.06,b+v*.165,.08,.004,1.09,.69,6)

tile = 2
for s in [-1,1]:
    for i in range(19):
        t = .08+i*.045
        length = .45*sin(pi*(t+.01))**.75
        base = complex(.5,t)
        blade(base,base+complex(s*length,.115),.039,-.023*s,rng.uniform(.85,1.1),.8,7)
stroke(.5+0j,.5+.975j,.017,1.18)
blade(.5+.855j,.5+.991j,.053,0,1.04,.92,6)

tile = 3
blade(.5+.03j,.5+.989j,.433,.023,1.,.68,18)
stroke(.5+0j,.5+.14j,.028,.97)
atlas.resize((2048,2048),Image.Resampling.LANCZOS).save(
    Path(__file__).resolve().parents[1]/"art/island/foliage.png")
