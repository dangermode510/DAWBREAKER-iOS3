#!/usr/bin/env python3
import argparse,collections,itertools,json
from pathlib import Path
import numpy as np
p=argparse.ArgumentParser();p.add_argument('reports',nargs='+',type=Path);p.add_argument('--top',type=int,default=10);args=p.parse_args()
def key(r):return (r['order'],r['stimulus'],r['rate'],r['input_peak_dbfs'],r['block'],tuple(r['chain']))
def expected(m):
    names=[a[0] for a in m['plugins']];keys=set()
    for order,size in itertools.product(m['orders'],m['sizes']):
        cs=[tuple(c) for c in m['explicit_chains'] if len(c)==size] if m.get('explicit_chains') else list(itertools.combinations(names,size))
        if order=='reverse':cs=[c[::-1] for c in cs]
        lim=m.get('debug_limit',0)
        if lim and lim<len(cs):cs=[cs[i] for i in np.linspace(0,len(cs)-1,lim,dtype=int)]
        for c in cs:
            if names.index(c[0])%m.get('shard_count',1)!=m.get('shard',0):continue
            for k,r,l,b in itertools.product(m['kinds'],m['rates'],m['levels'],m['blocks']):keys.add((order,k,r,l,b,c))
    return keys
rows=[];manifests=[];done=0;duplicates=0;seen=set()
for path in args.reports:
    m=None;final=None;local=[]
    for ln in path.open():
        try:r=json.loads(ln)
        except json.JSONDecodeError:continue
        if r.get('type')=='manifest':m=r
        elif r.get('type')=='complete':final=r['final_chain_conditions']
        elif r.get('complete'):local.append(r)
    if m is None:raise ValueError('missing manifest')
    manifests.append(m);planned=expected(m);local_keys={key(r) for r in local}
    if not local_keys<=planned:raise ValueError('unexpected chain condition')
    done+=int(final==len(local)==len(planned) and local_keys==planned)
    for r in local:
        if key(r) in seen:duplicates+=1
        else:rows.append(r);seen.add(key(r))
base={k:v for k,v in manifests[0].items() if k!='shard'}
if any({k:v for k,v in m.items() if k!='shard'}!=base for m in manifests):raise ValueError('different matrices; summarize separately')
shards={m.get('shard',0) for m in manifests};planned=set().union(*(expected(m) for m in manifests))
complete=len(shards)==len(manifests)==base.get('shard_count',1) and done==len(manifests) and duplicates==0 and seen==planned
print(json.dumps({'complete':complete,'finished_shards':done,'shards':sorted(shards),'expected_shards':base.get('shard_count',1),'expected_rows_for_supplied_shards':len(planned),'final_rows':len(rows),'duplicate_rows':duplicates,'coverage':dict(collections.Counter(r['stimulus']+' '+str(len(r['chain']))+'-stage '+r['order'] for r in rows)),'tone_candidates':sum(bool(r.get('candidate_count')) for r in rows),'peaks_above_0dbfs':sum(r['base_peak_dbfs']>0 for r in rows)},indent=2))
def label(r):return {k:r[k] for k in ['chain','stimulus','rate','block','input_peak_dbfs','order','base_peak_dbfs','residual_dbr','largest_candidate'] if k in r}
print('Largest controlled folded-line candidates (not proof until isolated)')
for r in sorted([r for r in rows if r.get('largest_candidate')],key=lambda r:r['largest_candidate'][0],reverse=True)[:args.top]:print(json.dumps(label(r)))
print('Largest sample-rate-dependent vocal residuals (NOT alias power)')
for r in sorted([r for r in rows if r['stimulus']=='vocal'],key=lambda r:r['residual_dbr'],reverse=True)[:args.top]:print(json.dumps(label(r)))
