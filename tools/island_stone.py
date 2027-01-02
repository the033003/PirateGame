"""Bake seamless limestone fractures and packed slope/roughness with NumPy and Pillow."""
from pathlib import Path
import numpy as np
from PIL import Image

root = Path(__file__).resolve().parents[1]
dest = root / 'art/island'
dest.mkdir(parents=True, exist_ok=True)
rng = np.random.default_rng(1798)
size = 1024
y,x = np.indices((size,size),dtype=np.float32)/size


def noise(width,height=None):
    height = height or width
    values = rng.standard_normal((height,width)).astype(np.float32)
    # A wrapped border lets the bicubic filter cross tile boundaries.
    img = Image.fromarray(np.pad(values,2,mode='wrap'))
    return np.asarray(img.resize((size,size),Image.Resampling.BICUBIC,box=(2,2,width+2,height+2)))


def cracks(u,v,w,h):
    seeds = rng.uniform(.14,.86,(h,w,2)).astype(np.float32)
    u,v = u*w,v*h
    i,j = np.floor(u).astype(int),np.floor(v).astype(int)
    near,second = np.full_like(x,10),np.full_like(x,10)
    for dx in (-1,0,1):
        for dy in (-1,0,1):
            points = seeds[(j+dy)%h,(i+dx)%w]
            d = np.hypot(u-i-dx-points[:,:,0],v-j-dy-points[:,:,1])
            second = np.minimum(second,np.maximum(near,d))
            near = np.minimum(near,d)
    return second-near


def save(name,channels):
    rgb = np.stack(channels,axis=2)
    Image.fromarray(np.clip(rgb*255,0,255).astype(np.uint8)).save(dest/(name+'.png'))


warp = noise(7)*.022+noise(24)*.003+noise(96)*.001
ridge = cracks(x+warp,y+.017*np.sin(x*2*np.pi)+warp*.56,3,8)
chips = cracks(x-warp,y+warp,18,21)
patch = noise(4)*.62+noise(12)*.33+noise(27)*.19
exposure = np.clip(.23+patch*.8+noise(16)*.32+noise(65)*.15,0,1)
seam = np.exp(-ridge*42)*exposure
chips = np.exp(-chips*29)*np.clip(.21-patch,0,1)
grain = np.asarray(Image.open(root/'textures/rock_face.png').convert('L').resize((size,size)))/255
pores = noise(340)*.4+noise(706)*.48+(grain-.35)
bed = noise(8,57)*.58+noise(32,122)*.31
relief = patch*3+bed*.9+pores*.29-seam*4-chips*1.7-np.exp(-ridge*8)*exposure*1.3
shade = .37+.063*patch+.055*bed+.054*pores-.21*seam-.085*chips-.05*np.exp(-ridge*8)*exposure
save('limestone',[shade*1.06,shade,shade*.94])
slopes = [.5+.27*(np.roll(relief,1,a)-np.roll(relief,-1,a)) for a in (1,0)]
save('limestone_surface',[*slopes,.78+.06*patch-.05*pores])
