#!/usr/bin/env python3
"""Whole-module active/bypassed parity and steady CPU test on original vs aligned workers."""
import numpy as np,subprocess,json,tempfile,pathlib,resource,sys
a=pathlib.Path(sys.argv[1]).resolve();b=pathlib.Path(sys.argv[2]).resolve()
settings={'tc.saturation':6,'tc.wow':2,'tc.flutter':2,'tc.noise':2}
with tempfile.TemporaryDirectory() as td:
    d=pathlib.Path(td);fs=48000;n=fs*3
    q=np.arange(n)/fs;x=(.21*np.sin(2*np.pi*220*q)+.09*np.sin(2*np.pi*997*q)).astype('<f4');src=np.column_stack([x,-.63*x]);src.astype('<f4').tofile(d/'in')
    def run(w,bypass):
        req={'name':'danger.tapecassette','rate':fs,'block':256,'uneven':True,'input':str(d/'in'),'output':str(d/'out'),'settings':settings|{'tc.bypass':bypass}}
        p=subprocess.run([str(w)],input=json.dumps(req)+'\n',text=True,capture_output=True,check=True)
        r=json.loads(p.stdout.strip().splitlines()[-1]);assert not r.get('error'),r
        return np.fromfile(d/'out',dtype='<f4').reshape(-1,2),r['latency']
    old,lo=run(a,0);new,ln=run(b,0);dry,ld=run(b,1)
    active=bool(np.array_equal(old,new));dry_exact=bool(np.array_equal(dry[ld:],src[:-ld]) and np.all(dry[:ld]==0))
    print(json.dumps({'active_bit_identical':active,'old_latency':lo,'new_latency':ln,'bypass_latency':ld,'steady_bypass_exact':dry_exact}),flush=True)
    assert active and dry_exact and lo==ln==ld==35
    for bypass in [0,1]:
        cpus={str(a):[],str(b):[]}
        for i in range(5):
            for w in ([a,b] if i%2==0 else [b,a]):
                req={'name':'danger.tapecassette','rate':fs,'block':256,'uneven':False,'input':str(d/'in'),'output':str(d/'out'),'settings':settings|{'tc.bypass':bypass}}
                k=12;before=resource.getrusage(resource.RUSAGE_CHILDREN)
                p=subprocess.run([str(w)],input=(json.dumps(req)+'\n')*k,text=True,capture_output=True,check=True)
                after=resource.getrusage(resource.RUSAGE_CHILDREN)
                assert all(not json.loads(line).get('error') for line in p.stdout.splitlines())
                cpus[str(w)].append(100*((after.ru_utime+after.ru_stime)-(before.ru_utime+before.ru_stime))/(n/fs*k))
        for w,v in cpus.items():print(json.dumps({'worker':w,'bypass':bypass,'median_pct_one_linux_core':float(np.median(v)),'trials':v}),flush=True)
