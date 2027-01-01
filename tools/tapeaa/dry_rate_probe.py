#!/usr/bin/env python3
"""Synthetic dry 13+17k tone fold screen at 44.1/48/96k against same 192k reference."""
import numpy as np,pathlib,tempfile,subprocess,json,sys
from scipy import signal
from math import gcd
b=pathlib.Path(sys.argv[1]).resolve()
def conv(x,s,d):
    if s==d:return x
    g=gcd(s,d);u,v=d//g,s//g
    fir=signal.firwin(2*96*max(u,v)+1,.96/max(u,v),window=('kaiser',12.0)).astype(np.float32)
    return signal.resample_poly(x,u,v,axis=0,window=fir).astype(np.float32)
def peaks(x,fs,targets):
    x=x[int(.65*fs):int(1.65*fs)];w=np.hanning(len(x));a=np.abs(np.fft.rfft(x*w[:,None],axis=0))*2/w.sum()
    return {str(k):float(20*np.log10(max(1e-15,np.max(a[max(0,k-3):k+4])))) for k in targets}
def targets(fs):
    direct=set();folded=set()
    for m in range(-5,6):
        for n in range(-5,6):
            if 1<=abs(m)+abs(n)<=5:
                f=abs(m*13000+n*17000)
                if f<=fs/2:direct.add(f)
                else:
                    a=abs((f+fs/2)%fs-fs/2)
                    if 100<a<.45*fs:folded.add(a)
    return sorted(int(f) for f in folded if all(abs(f-d)>30 for d in direct))
with tempfile.TemporaryDirectory() as td:
    t=pathlib.Path(td)
    for fs in (44100,48000,96000):
        rate=192000
        q=np.arange(fs*2,dtype=np.float64)/fs
        x=np.column_stack([np.sin(2*np.pi*13000*q)+np.sin(2*np.pi*17000*q),np.sin(2*np.pi*13000*q+.31)+np.sin(2*np.pi*17000*q+.62)])
        x*=np.minimum(np.minimum(q/.02,(q[-1]-q)/.02),1)[:,None]
        x*=10**(-6/20)/np.max(abs(x));x=np.pad(x.astype(np.float32),((0,fs//4),(0,0)));h=conv(x,fs,rate)
        out=[]
        for sr,sig,mode,lat in ((rate,h,'2x',23),(fs,x,'2x',23),(fs,x,'4x',35)):
            sig.tofile(t/'in');subprocess.run([str(b),str(sr),str(t/'in'),str(t/'out'),mode],check=True)
            y=np.fromfile(t/'out',dtype='<f4').reshape(-1,2)[lat:]
            if sr!=fs:y=conv(y,sr,fs)
            out.append(y)
        tar=targets(fs);r=peaks(out[0],fs,tar)
        n=[]
        for mode,y in zip(('2x','4x'),out[1:]):
            a=peaks(y,fs,tar);candidate=sorted(((v,k,v-r[k]) for k,v in a.items() if v>=-90 and v-r[k]>=12),reverse=True)
            n.append(len(candidate))
            print(json.dumps({'fs':fs,'mode':mode,'candidate_count':len(candidate),'largest':candidate[:3],'known_81k_fold':a.get(str(int(abs((81000+fs/2)%fs-fs/2))))}))
        assert n[1]==0 and (n[0]>0 if fs<96000 else n[0]==0)
