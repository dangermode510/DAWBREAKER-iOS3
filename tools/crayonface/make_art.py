#!/usr/bin/env python3
"""Draw the paper/wax variants of the largest stock face components ahead of time.
No user media involved. Run on the repository's own supplied stock art:
  python tools/crayonface/make_art.py DAWBREAKER.swiftpm/Resources
Retain exact source pixel geometry and transparency, and draw moving parts independently.
Smaller parts use the app's bounded, cached renderer instead.
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image

root=Path(sys.argv[1]);out=root/'CrayonFaces';out.mkdir(exist_ok=True)
paper=np.array([250,236,211],dtype=np.float32)
ink=np.array([66,40,72],dtype=np.float32)
# Stationary wax tooth; its structure repeats on a small paper tile rather than
# independent image noise. This also permits compact lossless transparent art.
yy,xx=np.mgrid[:64,:64]
seed=xx.astype(np.uint32)*np.uint32(1597334677)^yy.astype(np.uint32)*np.uint32(3812015801)
seed^=seed>>np.uint32(16);seed*=np.uint32(2246822519);seed^=seed>>np.uint32(13)
tooth=(seed&255).astype(np.float32)/255

def illustrate(image):
    a=np.asarray(image.convert('RGBA'))
    rgb=a[:,:,:3].astype(np.float32)/255
    hi=rgb.max(axis=2);lo=rgb.min(axis=2)
    l=rgb@np.array([.299,.587,.114],dtype=np.float32)
    valid=a[:,:,3]>=240
    # The faceplate's dominant substrate can be navy, bronze or silver.
    # Find the dominant RGB bin and paint that substrate as ivory with a
    # whisper of its original pigment. Both light and dark engraved marks
    # stay dark relative to the paper (not a solarised photo filter).
    bins=(np.minimum(15,(rgb*16).astype(np.int32)))
    encoded=(bins[:,:,0]<<8)|(bins[:,:,1]<<4)|bins[:,:,2]
    mode=np.bincount(encoded[valid],minlength=4096).argmax()
    base=np.array([(mode>>8)&15,(mode>>4)&15,mode&15],dtype=np.float32)/16+.03125
    contrast=np.abs(rgb-base[None,None,:]).max(axis=2)
    edge=np.zeros_like(l)
    edge[:,1:]=np.maximum(edge[:,1:],np.abs(l[:,1:]-l[:,:-1]))
    edge[:,:-1]=np.maximum(edge[:,:-1],np.abs(l[:,1:]-l[:,:-1]))
    edge[1:,:]=np.maximum(edge[1:,:],np.abs(l[1:,:]-l[:-1,:]))
    edge[:-1,:]=np.maximum(edge[:-1,:],np.abs(l[1:,:]-l[:-1,:]))
    coverage=np.clip(.035+contrast*1.48+edge*.7,.035,1)
    # Dark pencil on engravings, original hue on colored components. The
    # original background colour stays just as a trace of pastel-free wax.
    chroma=((hi-lo)>.18)&(hi>.20)
    scaled=np.maximum(.025,(rgb-lo[:,:,None]*.7)*(.82/np.maximum(hi,.01))[:,:,None])*255
    pigment=np.where(chroma[:,:,None],scaled,ink)
    h,w=l.shape; tex=tooth[np.arange(h)[:,None]%64,np.arange(w)[None,:]%64]
    hatch=((np.arange(w)[None,:]+2*np.arange(h)[:,None])%7<2)*.105
    wax=np.clip(coverage*np.where(tex>.78,.72,1)+hatch,0,.98)
    color=(paper[None,None,:]*(.945+.055*tex[:,:,None]))*(1-wax[:,:,None])+pigment*wax[:,:,None]
    a=np.array(a,copy=True);a[:,:,:3]=np.clip(np.round(color/4)*4,0,255).astype(np.uint8)
    return Image.fromarray(a,'RGBA')

n=0;size=0
for folder in ('VintageComp','VintageEQ','FXFaces'):
    for p in sorted((root/folder).glob('*')):
        if p.suffix.lower() not in ('.jpg','.png','.jpeg'):continue
        with Image.open(p) as im:
            if im.width*im.height <= 1024*1024:continue
            result=illustrate(im)
            dest=out/('crayon_'+p.stem+('.jpg' if p.suffix.lower() in ('.jpg','.jpeg') else '.png'))
            if dest.suffix=='.jpg':result.convert('RGB').save(dest,quality=74,optimize=True)
            else:result.save(dest,compress_level=6)
            if dest.suffix=='.png':
                with Image.open(dest) as check:
                    assert check.size==im.size and np.array_equal(np.asarray(check.getchannel('A')),np.asarray(im.convert('RGBA').getchannel('A')))
            n+=1;size+=dest.stat().st_size
print(f'{n} large stock artworks; {size/1048576:.2f} MiB, original dimensions and PNG alpha verified')
