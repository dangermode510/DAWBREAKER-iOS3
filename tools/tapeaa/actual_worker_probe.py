#!/usr/bin/env python3
"""Matched actual Swift module-worker isolation and whole-module CPU/latency checks.
All input is either the controlled synthetic HALO fixture or a generated 220/997Hz tone."""
import argparse,json,pathlib,subprocess,tempfile,resource
import numpy as np
p=argparse.ArgumentParser();p.add_argument('--baseline',type=pathlib.Path,required=True);p.add_argument('--fixed',type=pathlib.Path,required=True);p.add_argument('--fixture-dir',type=pathlib.Path,required=True);a=p.parse_args()
settings={'tc.saturation':6,'tc.wow':0,'tc.flutter':0,'tc.noise':0}
def run(w,fs,inp,out,extra=None,blocks=1024,uneven=True):
    q={'name':'danger.tapecassette','rate':fs,'block':blocks,'uneven':uneven,'input':str(inp),'output':str(out),'settings':settings| (extra or {})}
    result=subprocess.run([str(w.resolve())],input=json.dumps(q)+'\n',text=True,capture_output=True,check=True)
    r=json.loads(result.stdout.strip().splitlines()[-1]);assert not r.get('error'),r
    return np.fromfile(out,dtype='<f4').reshape(-1,2),r['latency']
with tempfile.TemporaryDirectory() as td:
    t=pathlib.Path(td); rows=[]
    for w in [a.baseline,a.fixed]:
        for fs in [48000,192000]:
            inp=a.fixture_dir/f'halo-prefix-{fs}.f32'
            y,lat=run(w,fs,inp,t/'out.f32')
            # Match same metrics as native fixture and chain audit, output latency removed.
            seg=y[lat+int(.65*fs):lat+int(1.65*fs)]
            win=np.hanning(len(seg));spec=np.abs(np.fft.rfft(seg*win[:,None],axis=0))*2/win.sum()
            peak=lambda hz:float(20*np.log10(max(1e-15,np.max(spec[max(0,hz-3):hz+4]))))
            row={'worker':str(w),'rate':fs,'latency':lat,'7k':peak(7000),'15k':peak(15000),'rms_dbfs':float(20*np.log10(np.sqrt(np.mean(np.square(y[lat:lat+2*fs],dtype=np.float64)))))}
            z,lat2=run(w,fs,inp,t/'out.f32',blocks=256,uneven=False)
            row['block_equal']=bool(np.array_equal(y,z) and lat==lat2);rows.append(row);print(json.dumps(row),flush=True)
    # Whole module CPU incl fixed worker protocol/I/O. Same 3s signal, one worker process,
    # repeated requests; alternation reduces CPU-frequency scheduling bias.
    fs=48000;n=fs*3;time=np.arange(n)/fs
    x=(.21*np.sin(2*np.pi*220*time)+.09*np.sin(2*np.pi*997*time)).astype('<f4')
    i=t/'input.f32';np.column_stack([x,-.63*x]).astype('<f4').tofile(i)
    measurements={str(w):[] for w in (a.baseline,a.fixed)}
    for round_ in range(3):
        for w in ([a.baseline,a.fixed] if round_%2==0 else [a.fixed,a.baseline]):
            q={'name':'danger.tapecassette','rate':fs,'block':256,'uneven':False,'input':str(i),'output':str(t/'out.f32'),'settings':settings}
            repeats=8;before=resource.getrusage(resource.RUSAGE_CHILDREN)
            r=subprocess.run([str(w.resolve())],input=(json.dumps(q)+'\n')*repeats,text=True,capture_output=True,check=True)
            after=resource.getrusage(resource.RUSAGE_CHILDREN)
            assert all(not json.loads(line).get('error') for line in r.stdout.splitlines())
            cpu=100*((after.ru_utime+after.ru_stime)-(before.ru_utime+before.ru_stime))/(n/fs*repeats)
            measurements[str(w)].append(cpu)
    for w,v in measurements.items():print(json.dumps({'worker':w,'cpu_pct_one_linux_core':v,'median_pct':float(np.median(v))}),flush=True)
