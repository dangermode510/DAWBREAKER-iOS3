#!/usr/bin/env python3
import argparse,json
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--baseline',nargs='+',type=Path,required=True);p.add_argument('--fixed',nargs='+',type=Path);p.add_argument('--select-worst',type=int);p.add_argument('--control',action='store_true');args=p.parse_args()
def load(paths):
    rows={};ms=[]
    for path in paths:
        for ln in path.open():
            try:r=json.loads(ln)
            except json.JSONDecodeError:continue
            if r.get('type')=='manifest':ms.append(r)
            if not r.get('complete'):continue
            k=(r['order'],r['stimulus'],r['rate'],r['input_peak_dbfs'],r['block'],tuple(r['chain']))
            if k in rows:raise ValueError('duplicate condition')
            rows[k]=r
    return rows,ms
old,om=load(args.baseline)
if args.select_worst:
    names=[v[0] for v in om[0]['plugins']];seen=set();counts={6:0,10:0};controls=set()
    for r in sorted([r for r in old.values() if r.get('largest_candidate')],key=lambda r:r['largest_candidate'][0],reverse=True):
        c=tuple(sorted(r['chain'],key=names.index));size=len(c)
        if c in seen:continue
        include=False
        if 'FORMANT' in c and counts[size]<args.select_worst:counts[size]+=1;include=True
        elif 'FORMANT' not in c and args.control and size not in controls:controls.add(size);include=True
        if include:print(','.join(c));seen.add(c)
    exit()
if not args.fixed:p.error('--fixed required for comparison')
new,nm=load(args.fixed)
for f in ['plugins','private_input_sha256','vocal_start_seconds','vocal_max_seconds']:
    if om[0].get(f)!=nm[0].get(f):raise ValueError('unmatched '+f)
for k,b in new.items():
    if k not in old:raise ValueError('fixed condition missing from baseline')
    a=old[k];row={field:b[field] for field in ['chain','order','stimulus','rate','block','input_peak_dbfs']}
    for field in ['base_rms_dbfs','base_peak_dbfs','residual_dbr','base_latency_frames']:
        row['old_'+field]=a[field];row['new_'+field]=b[field]
    if b['stimulus']=='tones':
        row.update(old_candidate_count=a.get('candidate_count'),new_candidate_count=b.get('candidate_count'),old_largest=a.get('largest_candidate'),new_largest=b.get('largest_candidate'))
        if a.get('largest_candidate'):
            f=a['largest_candidate'][1];x=a['fold_lines'][f]['base_dbfs'];y=b['fold_lines'][f]['base_dbfs']
            row.update(old_worst_frequency_hz=f,old_line_dbfs=x,new_line_dbfs=y,line_reduction_db=x-y,relative_line_reduction_db=(x-a['base_rms_dbfs'])-(y-b['base_rms_dbfs']))
    print(json.dumps(row))
