#!/usr/bin/env python3
"""Actual DAWBREAKER processor chain offline audit. All audio and reports remain local."""
import argparse, hashlib, itertools, json, math, os, subprocess, tempfile
from pathlib import Path
from math import gcd
from functools import lru_cache
import numpy as np
from scipy import signal
from scipy.io import wavfile
PLUGINS=[
 ('MIC CHECK','stock','MIC CHECK',{'miccheck.drive':30}),
 ('HUSH','stock','HUSH',{'hush.noise':12}),
 ('PITCHLINE','stock','PITCHLINE',{'pitchline.songkey':0,'pitchline.speed':20,'pitchline.humanize':25,'pitchline.vibrato':25}),
 ('FORMANT','stock','FORMANT',{'formant.shift':2,'formant.drive':25}),
 ('PRISM EQ','stock','PRISM EQ',{}),
 ('SCULPT','modules','danger.sculpt',{'sculpt.hm.gain':-3,'sculpt.hf.gain':3}),
 ('SIBIL','modules','danger.sibil',{'sibil.frequency':6500,'sibil.threshold':-27,'sibil.range':6}),
 ('FET','stock','FET',{'fet.input':29,'fet.output':24}),
 ('OPTO','stock','OPTO',{'opto.gain':55,'opto.peak':45}),
 ('TAPE CASSETTE','modules','danger.tapecassette',{'tc.saturation':6,'tc.wow':0,'tc.flutter':0,'tc.noise':0}),
 ('EXCITER','stock','EXCITER',{'exciter.drive':55,'exciter.harmonics':50}),
 ('HALO','stock','HALO',{'halo.mix':15,'halo.decay':1.2,'halo.moddepth':0})]
MODULE_PLUGINS=[
 ('SILENCE','modules','danger.silence',{'silence.threshold':-45,'silence.range':-15}),
 ('TUNE','modules','danger.tune',{'tune.followkey':0,'tune.speed':20}),
 ('VOXFORM','modules','danger.voxform',{'voxform.formant':2}),
 ('SCULPT','modules','danger.sculpt',{'sculpt.hm.gain':-3,'sculpt.hf.gain':3}),
 ('SIBIL','modules','danger.sibil',{'sibil.frequency':6500,'sibil.threshold':-27,'sibil.range':6}),
 ('FAST','modules','danger.fast',{}),('GLOW','modules','danger.glow',{'glow.gain':5}),
 ('PRESS','modules','danger.press',{}),('TAPE CASSETTE','modules','danger.tapecassette',{'tc.saturation':6,'tc.wow':0,'tc.flutter':0,'tc.noise':0}),
 ('PLATE','modules','danger.plate',{'plate.mix':1.5}),('EQ COMP','modules','danger.eqcomp',{}),('SPACE','modules','danger.space',{'space.mix':15})]
NAMES={p[0]:p for p in PLUGINS}; F1,F2=13000,17000
def db(x):return float(20*np.log10(max(1e-15,x)))
def rms(x):return float(np.sqrt(np.mean(np.square(x,dtype=np.float64))))
@lru_cache(maxsize=16)
def resample_taps(up,down):
    n=2*96*max(up,down)+1
    return signal.firwin(n,0.96/max(up,down),window=('kaiser',12.0)).astype(np.float32)
def resample(x,src,dst):
    if src==dst:return x.astype(np.float32)
    g=gcd(src,dst);up,down=dst//g,src//g
    return signal.resample_poly(x,up,down,axis=0,window=resample_taps(up,down)).astype(np.float32)
def read_vocal(path,start,seconds):
    sr,x=wavfile.read(path)
    if x.ndim==1:x=np.repeat(x[:,None],2,axis=1)
    if x.ndim!=2 or x.shape[1]!=2:raise ValueError('Supply mono or stereo WAV')
    if np.issubdtype(x.dtype,np.signedinteger):x=x.astype(np.float32)/max(-int(np.iinfo(x.dtype).min),1)
    elif x.dtype==np.uint8:x=(x.astype(np.float32)-128)/128
    else:x=x.astype(np.float32)
    x=x[round(start*sr):round((start+seconds)*sr)]
    if len(x)<sr//2 or not np.isfinite(x).all() or np.max(np.abs(x))<1e-5:raise ValueError('Invalid/silent excerpt')
    return sr,x
def stimulus(kind,rate,level,vocal):
    if kind=='vocal':
        orig,x=vocal;x=resample(x,orig,rate)
    else:
        t=np.arange(rate*2,dtype=np.float64)/rate
        if kind=='tones':x=np.column_stack([np.sin(2*np.pi*F1*t)+np.sin(2*np.pi*F2*t),np.sin(2*np.pi*F1*t+.31)+np.sin(2*np.pi*F2*t+.62)])
        elif kind=='sweep':
            x=signal.chirp(t,1000,t[-1],18000,method='logarithmic');x=np.column_stack([x,x])
        else:raise ValueError(kind)
        ramp=np.minimum(np.minimum(t/.02,(t[-1]-t)/.02),1);x*=ramp[:,None]
    x=x*(10**(level/20)/np.max(np.abs(x)))
    return np.pad(x.astype(np.float32),((0,rate//4),(0,0))),len(x)
def folded_targets(rate):
    direct=set();folded=set()
    for m in range(-5,6):
        for n in range(-5,6):
            if not 1<=abs(m)+abs(n)<=5:continue
            f=abs(m*F1+n*F2)
            if f<=rate/2:direct.add(f)
            else:
                a=abs((f+rate/2)%rate-rate/2)
                if 100<a<rate*.45:folded.add(a)
    return sorted(f for f in folded if all(abs(f-d)>30 for d in direct))
def tone_peaks(x,rate,targets):
    seg=x[int(.65*rate):int(1.65*rate)]
    if len(seg)<rate:raise ValueError('probe too short')
    w=np.hanning(len(seg));spec=np.abs(np.fft.rfft(seg*w[:,None],axis=0))*2/w.sum()
    def peak(f):
        k=round(f*len(seg)/rate);return float(np.max(spec[max(0,k-3):k+4]))
    return {str(int(f)):db(peak(f)) for f in targets}
def metrics(lo,hi,rate,ref,tlo,thi,n,kind):
    if tlo+n>len(lo) or thi+math.ceil(n*ref/rate)>len(hi):raise ValueError('latency exceeds post-roll')
    a=lo[tlo:tlo+n];b=resample(hi[thi:],ref,rate)[:n];n=min(len(a),len(b));a=a[:n];b=b[:n];diff=a-b
    out={'base_rms_dbfs':db(rms(a)),'reference_rms_dbfs':db(rms(b)),'base_peak_dbfs':db(np.max(np.abs(a))),'reference_peak_dbfs':db(np.max(np.abs(b))),
         'residual_dbfs':db(rms(diff)),'residual_dbr':db(rms(diff)/max(rms(b),1e-15)),'base_latency_frames':tlo,'reference_latency_frames':thi}
    # Residual is not alias power; only screened narrow controlled fold-line candidates.
    if kind=='tones':
        targets=folded_targets(rate);pa,pb=tone_peaks(a,rate,targets),tone_peaks(b,rate,targets)
        out['fold_lines']={k:{'base_dbfs':pa[k],'reference_dbfs':pb[k],'excess_db':pa[k]-pb[k]} for k in pa}
        candidates=[(v['base_dbfs'],k) for k,v in out['fold_lines'].items() if v['base_dbfs']>=-90 and v['excess_db']>=12]
        out['candidate_count']=len(candidates);out['largest_candidate']=max(candidates,default=None)
    return out
class Workers:
    def __init__(self,build,tmp):
        self.tmp=tmp
        self.processes={family:subprocess.Popen([str(build/exe)],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,bufsize=1) for family,exe in [('stock','stock/check'),('modules','modules/modules')] if family in {p[1] for p in PLUGINS}}
    def close(self):
        for p in self.processes.values():
            p.stdin.close()
            try:p.wait(timeout=5)
            except subprocess.TimeoutExpired:p.kill();p.wait()
    def apply(self,name,x,rate,block,uneven):
        _,family,ident,settings=NAMES[name];ip=self.tmp/'in.f32';op=self.tmp/'out.f32'
        x.astype('<f4').tofile(ip);op.unlink(missing_ok=True)
        req=dict(name=ident,rate=rate,block=block,uneven=uneven,input=str(ip),output=str(op),settings=settings)
        p=self.processes[family];p.stdin.write(json.dumps(req)+'\n');p.stdin.flush();line=p.stdout.readline()
        if not line:raise RuntimeError(f'{family} DSP worker terminated')
        reply=json.loads(line)
        if reply.get('error'):raise RuntimeError(f'{name}: {reply["error"]}')
        raw=np.fromfile(op,dtype='<f4')
        if raw.size!=x.size or not np.isfinite(raw).all():raise RuntimeError(f'{name}: invalid output')
        return raw.reshape(x.shape),int(reply['latency'])
def combinations(subset_size,reverse=False):
    for ix in itertools.combinations(range(len(PLUGINS)),subset_size):
        chain=tuple(PLUGINS[i][0] for i in ix);yield chain[::-1] if reverse else chain
def trie(chains):
    root={}
    for chain in chains:
        node=root
        for name in chain:node=node.setdefault(name,{})
        node[None]={}
    return root
def walk(workers,node,a,b,rate,ref,block,uneven,n,kind,path=(),la=0,lb=0,prior=None):
    now=metrics(a,b,rate,ref,la,lb,n,kind)
    if path:
        delta=None if prior is None else now['residual_dbr']-prior['residual_dbr']
        yield {'chain':list(path),'complete':None in node,'last_plugin':path[-1],'rate':rate,'reference_rate':ref,'block':block,'uneven':uneven,'stimulus':kind,'last_stage_residual_delta_db':delta,**now}
    for name,children in node.items():
        if name is None:continue
        l,dl=workers.apply(name,a,rate,block,uneven);h,dh=workers.apply(name,b,ref,block,uneven)
        yield from walk(workers,children,l,h,rate,ref,block,uneven,n,kind,path+(name,),la+dl,lb+dh,now)
def selftest():
    assert len(list(combinations(6)))==924 and len(list(combinations(10)))==66
    assert len({c for r in [False,True] for s in [6,10] for c in combinations(s,r)})==1980
    sr=48000;rr=192000;x,n=stimulus('tones',sr,-12,None);hi=resample(x,sr,rr)
    base=metrics(x,hi,sr,rr,0,0,n,'tones')
    assert base['candidate_count']==0 and base['residual_dbr']<-60,base
    t=np.arange(len(x))/sr;target=folded_targets(sr)[0];y=x+.002*np.sin(2*np.pi*target*t)[:,None]
    bad=metrics(y,hi,sr,rr,0,0,n,'tones')
    assert bad['candidate_count']>=1 and abs(bad['fold_lines'][str(int(target))]['base_dbfs']-db(.002))<.3,bad
    l,h=137,819;delayed=np.pad(x,((l,0),(0,0)));delayed_hi=np.pad(hi,((h,0),(0,0)))
    aligned=metrics(delayed,delayed_hi,sr,rr,l,h,n,'tones')
    assert abs(aligned['residual_dbr']-base['residual_dbr'])<.01
    print(json.dumps({'subsets6':924,'subsets10':66,'forward_reverse':1980,'baseline_residual_dbr':base['residual_dbr'],'injected_fold_hz':target,'injected_fold_dbfs':bad['fold_lines'][str(int(target))]['base_dbfs'],'aligned_latency_check':'PASS'}))
def main():
    global PLUGINS,NAMES
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--selftest',action='store_true');ap.add_argument('--build',type=Path)
    ap.add_argument('--pool',choices=['mixed','modules'],default='mixed')
    ap.add_argument('--chain',action='append');ap.add_argument('--vocal',type=Path);ap.add_argument('--synthetic-only',action='store_true')
    ap.add_argument('--output',type=Path);ap.add_argument('--resume',action='store_true');ap.add_argument('--source-commit',default='unspecified')
    ap.add_argument('--sizes',type=int,nargs='+',choices=[6,10],default=[6,10]);ap.add_argument('--rates',type=int,nargs='+',choices=[44100,48000,96000],default=[44100,48000])
    ap.add_argument('--levels',type=float,nargs='+',default=[-18,-6]);ap.add_argument('--blocks',type=int,nargs='+',choices=[64,128,256,512,1024],default=[64,1024])
    ap.add_argument('--orders',nargs='+',choices=['forward','reverse'],default=['forward','reverse']);ap.add_argument('--stimuli',nargs='+',choices=['vocal','tones','sweep'])
    ap.add_argument('--shard-count',type=int,default=1);ap.add_argument('--shard',type=int,default=0)
    ap.add_argument('--include-sweep',action='store_true');ap.add_argument('--seconds',type=float,default=3.0);ap.add_argument('--start',type=float,default=0);ap.add_argument('--limit',type=int,default=0)
    args=ap.parse_args()
    if args.selftest:selftest();return
    if args.pool=='modules':PLUGINS=MODULE_PLUGINS;NAMES={p[0]:p for p in PLUGINS}
    explicit=[]
    for c in args.chain or []:
        names=tuple(n.strip() for n in c.split(','))
        if len(names) not in (6,10) or len(set(names))!=len(names) or not all(n in NAMES for n in names):ap.error('invalid distinct 6- or 10-plugin chain')
        explicit.append(names)
    if not args.build or not args.output or bool(args.vocal)==bool(args.synthetic_only):ap.error('Provide --build,--output and exactly one of --vocal or --synthetic-only')
    vocal=read_vocal(args.vocal,args.start,args.seconds) if args.vocal else None
    kinds=args.stimuli or (['tones']+(['vocal'] if vocal else [])+(['sweep'] if args.include_sweep else []))
    if 'vocal' in kinds and not vocal:ap.error('--stimuli vocal requires private --vocal WAV')
    if args.shard_count<1 or not 0<=args.shard<args.shard_count:ap.error('invalid shard')
    os.umask(0o077)
    manifest={'type':'manifest','plugins':PLUGINS,'user_vocal_included':bool(vocal),'kinds':kinds,'rates':args.rates,'blocks':args.blocks,'levels':args.levels,'orders':args.orders,'sizes':args.sizes,'debug_limit':args.limit,'explicit_chains':explicit,'pool':args.pool,'shard':args.shard,'shard_count':args.shard_count,'source_commit':args.source_commit,'vocal_start_seconds':args.start,'vocal_max_seconds':args.seconds,'private_input_sha256':hashlib.sha256(args.vocal.read_bytes()).hexdigest() if args.vocal else None,'worker_sha256':{family:hashlib.sha256((args.build/exe).read_bytes()).hexdigest() for family,exe in [('stock','stock/check'),('modules','modules/modules')] if family in {p[1] for p in PLUGINS}}}
    manifest=json.loads(json.dumps(manifest))
    def key(r):return (r['order'],r['rate'],r['input_peak_dbfs'],r['block'],r['stimulus'],tuple(r['chain']))
    seen=set()
    if args.resume:
        with args.output.open('rb+') as previous:
            if json.loads(previous.readline())!=manifest:raise ValueError('resume configuration/input/build differs')
            while True:
                pos=previous.tell();line=previous.readline()
                if not line:break
                try:row=json.loads(line)
                except json.JSONDecodeError:
                    if previous.read(1):raise
                    previous.seek(pos);previous.truncate();break
                if row.get('type')=='complete':print('report already complete');return
                if row.get('complete'):seen.add(key(row))
    with tempfile.TemporaryDirectory(prefix='daw-vocalchains-') as td,args.output.open('a' if args.resume else 'x') as report:
        worker=Workers(args.build.resolve(),Path(td))
        try:
            if not args.resume:report.write(json.dumps(manifest)+'\n');report.flush()
            done=len(seen)
            for order,rate,level,block,kind in itertools.product(args.orders,args.rates,args.levels,args.blocks,kinds):
                chains=[]
                for size in args.sizes:
                    cs=([c[::-1] if order=='reverse' else c for c in explicit if len(c)==size] if explicit else list(combinations(size,order=='reverse')))
                    if args.limit and args.limit<len(cs):cs=[cs[i] for i in np.linspace(0,len(cs)-1,args.limit,dtype=int)]
                    chains.extend(c for c in cs if [p[0] for p in PLUGINS].index(c[0])%args.shard_count==args.shard)
                chains=[c for c in chains if (order,rate,level,block,kind,c) not in seen]
                if not chains:continue
                lo,n=stimulus(kind,rate,level,vocal);ref=min(rate*4,192000);hi=resample(lo,rate,ref)
                report.write(json.dumps({'type':'stimulus_baseline','order':order,'stimulus':kind,'rate':rate,'reference_rate':ref,'block':block,'input_peak_dbfs':level,**metrics(lo,hi,rate,ref,0,0,n,kind)})+'\n')
                for row in walk(worker,trie(chains),lo,hi,rate,ref,block,block==1024,n,kind):
                    row.update(order=order,input_peak_dbfs=level);report.write(json.dumps(row)+'\n')
                    if row['complete']:done+=1;report.flush()
                report.flush();print(f'{order} {rate}Hz {level}dB {block} {kind}: {done} complete chain conditions',flush=True)
            report.write(json.dumps({'type':'complete','final_chain_conditions':done})+'\n')
        finally:worker.close()
if __name__=='__main__':main()
