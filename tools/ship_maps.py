"""Bake repeatable linear value, normal XY and roughness maps. Requires numpy and Pillow."""
from pathlib import Path
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "art/ship"
rng = np.random.default_rng(1715)
tau = 2*np.pi


def grid(n):
    global x, y, size
    size = n
    y, x = np.indices((n, n), dtype=np.float32)/n


def noise(w, h):
    # Periodic bicubic value noise, independent scale along/across the fibres.
    field = np.pad(rng.standard_normal((h, w)).astype('f'), 2, mode='wrap')
    return np.asarray(Image.fromarray(field).resize((size, size), Image.Resampling.BICUBIC,
                      box=(2, 2, w+2, h+2)))


def synth(name):
    base = Image.open(ROOT / f'textures/{name}.png').convert('L').resize((size, size))
    z = np.asarray(base, dtype='f')
    return (z-z.mean())/z.std()


def pack(name, value, bump, rough):
    dx = np.roll(bump, 1, 1)-np.roll(bump, -1, 1)
    dy = np.roll(bump, -1, 0)-np.roll(bump, 1, 0)
    inv = .5/np.sqrt(1+dx*dx+dy*dy)
    data = np.stack([value, .5+inv*dx, .5+inv*dy, rough], axis=-1)
    Image.fromarray((255*np.clip(data, 0, 1)).astype('uint8')).save(DEST / (name+'.png'))


grid(1024)
pores = synth('bark_willow').T
grain = y+.009*noise(3, 6)+.001*noise(12, 24)
knots = 0
for cx, cy, r in [(.28,.38,1),(.74,.82,.7),(.57,.14,.52),(.93,.59,.38)]:
    dx, dy = (x-cx)/(.05*r), (y-cy)/(.034*r)
    d = dx*dx+dy*dy
    grain += .025*r*dy*np.exp(-d*.48)
    knots += np.exp(-d*2.5)+.34*np.exp(-d)*np.cos(d*21)
rings = (.5+.5*np.sin(tau*(grain*49+.18*noise(4,18))))**5
fibres = noise(11,410)
cuts = np.maximum(0, noise(6,320)-1.52)
sun = noise(4,30)
v = .79+.043*sun-.104*rings+.041*fibres-.17*cuts-.32*knots+.027*pores
pack("oak", v, .07*fibres-.38*cuts-.14*rings+.046*pores, .71-.12*(v-.7)+.06*sun-.04*pores)

grid(512)
salt = synth('coast_sand_01')
oxide = noise(7,7)+.55*noise(30,30)+.27*salt
pit = np.clip(-oxide-1.05,0,1)
scratches = np.maximum(0,noise(13,380)-1.67)
pack("alloy", .83-.41*pit+.046*oxide+.032*salt-.18*scratches,
     .034*salt-.08*pit-.16*scratches, .34+.34*pit+.044*salt)
a, b = np.sin(tau*64*x), np.sin(tau*64*y)
weave = .45*(a*a+b*b)+.55*a*b
flax = noise(9,210)+noise(210,9)
pack("canvas", .79+.094*weave+.016*flax+.034*noise(5,5)+.012*salt, .16*weave+.02*flax, .86-.1*weave)
twist = tau*(x*6+y*4+.013*noise(7,7))
strand = (.5+.5*np.cos(twist))**.37
hair = np.sin(tau*(x*34+y*53)+2*strand)
pack("hemp", .44+.47*strand+.048*hair+.034*salt, .64*strand+.053*hair+.021*salt, .92-.2*strand)
