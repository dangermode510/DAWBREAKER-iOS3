#!/usr/bin/env python3
"""Generate (optional exact HALO worker) and measure the severe controlled synthetic probe.
No user recordings used. Requires numpy/scipy and TAPE_TEST_BINARY compiled by check.sh.
Usage: python tools/tapeaa/fixture_probe.py ./tapeaa --halo-worker /path/stock/check
   or: python tools/tapeaa/fixture_probe.py ./tapeaa --fixture-dir /path/synthetic-fixtures
"""
import argparse,json,math,subprocess,tempfile
from pathlib import Path
import numpy as np
from scipy import signal
from math import gcd
def db(x): return float(20*np.log10(max(1e-15,x)))
def rate_convert(x,src,dst):
    if src==dst:return x.astype(np.float32)
    g=gcd(src,dst);up,down=dst//g,src//g
    taps=signal.firwin(2*96*max(up,down)+1,0.96/max(up,down),window=('kaiser',12.0)).astype(np.float32)
    return signal.resample_poly(x,up,down,axis=0,window=taps).astype(np.float32)
def source():
    r=48000;t=np.arange(r*2,dtype=np.float64)/r
    x=np.column_stack([np.sin(2*np.pi*13000*t)+np.sin(2*np.pi*17000*t),np.sin(2*np.pi*13000*t+.31)+np.sin(2*np.pi*17000*t+.62)])
    x*=np.minimum(np.minimum(t/.02,(t[-1]-t)/.02),1)[:,None]
    x*=10**(-6/20)/np.max(np.abs(x))
    return np.pad(x.astype(np.float32),((0,r//4),(0,0)))
def fixture(worker,tmp,fs):
    inpath=tmp/f'in-{fs}.f32';outpath=tmp/f'halo-prefix-{fs}.f32'
    rate_convert(source(),48000,fs).astype('<f4').tofile(inpath)
    req={'name':'HALO','rate':fs,'block':1024,'uneven':True,'input':str(inpath),'output':str(outpath),
        'settings':{'halo.mix':15,'halo.decay':1.2,'halo.moddepth':0}}
    p=subprocess.run([str(worker)],input=json.dumps(req)+'\n',text=True,capture_output=True,check=True)
    r=json.loads(p.stdout.strip().splitlines()[-1])
    assert not r.get('error') and r.get('latency')==0,r
    return outpath
def targets(rate):
    direct=set();folded=set()
    for m in range(-5,6):
      for n in range(-5,6):
        if not 1<=abs(m)+abs(n)<=5:continue
        f=abs(m*13000+n*17000)
        if f<=rate/2:direct.add(f)
        else:
          a=abs((f+rate/2)%rate-rate/2)
          if 100<a<rate*.45:folded.add(a)
    return sorted(f for f in folded if all(abs(f-d)>30 for d in direct))
def peak(x,fs,f):
    q=x[int(.65*fs):int(1.65*fs)];w=np.hanning(len(q))
    spec=np.abs(np.fft.rfft(q*w[:,None],axis=0))*2/w.sum();k=round(f*len(q)/fs)
    return db(np.max(spec[max(0,k-3):k+4]))
def run(binary,fs,inp,tmp,qual):
    output=tmp/f'tape-{fs}-{qual}.f32'
    subprocess.run([str(binary),str(fs),str(inp),str(output),qual],check=True)
    x=np.fromfile(output,dtype='<f4').reshape(-1,2)
    return x[23 if qual=='2x' else 35:]
p=argparse.ArgumentParser();p.add_argument('binary',type=Path);g=p.add_mutually_exclusive_group(required=True)
g.add_argument('--halo-worker',type=Path);g.add_argument('--fixture-dir',type=Path)
a=p.parse_args()
with tempfile.TemporaryDirectory() as d:
    t=Path(d); files={}
    for fs in (48000,192000):
        files[fs]=fixture(a.halo_worker.resolve(),t,fs) if a.halo_worker else a.fixture_dir/f'halo-prefix-{fs}.f32'
    ref=rate_convert(run(a.binary.resolve(),192000,files[192000],t,'2x'),192000,48000)[:96000]
    rows=[]
    for mode in ('2x','4x'):
        x=run(a.binary.resolve(),48000,files[48000],t,mode)[:96000]
        pairs={int(f):{'base_dbfs':peak(x,48000,f),'reference_dbfs':peak(ref,48000,f)} for f in targets(48000)}
        for k,v in pairs.items():v['excess_db']=v['base_dbfs']-v['reference_dbfs']
        screened=[(v['base_dbfs'],k) for k,v in pairs.items() if v['base_dbfs']>=-90 and v['excess_db']>=12]
        row={'quality':mode,'base_rms_dbfs':db(np.sqrt(np.mean(np.square(x,dtype=np.float64)))),'base_peak_dbfs':db(np.max(np.abs(x))),'reference_rms_dbfs':db(np.sqrt(np.mean(np.square(ref,dtype=np.float64)))),'candidate_count':len(screened),'largest_candidate':max(screened,default=None),'7k':pairs[7000],'15k':pairs[15000]}
        print(json.dumps(row));rows.append(row)
    assert rows[0]['candidate_count']>=1 and rows[1]['candidate_count']==0
    assert rows[0]['15k']['base_dbfs']-rows[1]['15k']['base_dbfs']>25
    assert rows[0]['7k']['base_dbfs']-rows[1]['7k']['base_dbfs']>12
    assert abs(rows[0]['base_rms_dbfs']-rows[1]['base_rms_dbfs'])<.1
