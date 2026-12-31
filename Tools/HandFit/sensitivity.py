"""Secondary analysis after freezing the main comparison.
Randomly subsample the training characters, retaining one variant of each.
The same held-out glyphs and frozen choices are used at every sample size.
"""
import argparse, json, os
from pathlib import Path
import numpy as np
from train import split, sampled, mean, metric, apply, fit, save, read_data
def run():
    parser=argparse.ArgumentParser()
    parser.add_argument('examples');parser.add_argument('faces');parser.add_argument('dest')
    parser.add_argument('--matched',help='Optional reference set. Exactly one variant for each of 15 training characters, in the same format as the examples.')
    args=parser.parse_args()
    dest=Path(args.dest)
    if dest.exists():raise SystemExit("Choose a new file for the result")
    os.umask(0o077)
    face=json.loads(Path(args.faces).read_text(encoding='utf8'))['kai']
    data={c:v for c,v in read_data(args.examples).items() if c in face}
    pool=sorted(c for c in data if split(c)=='train')
    test={c:v for c,v in data.items() if split(c)=='test'}
    if len(pool)<24 or not test:raise SystemExit('Need at least 24 training characters and 1 held-out character')
    base=metric(face,test,'test')
    def compare(s):
        net=fit(sampled(face,s),0,full=True,steps=250)
        result=metric(apply({c:face[c] for c in test},net),test,'test')
        return dict(distance=mean(result),gain=1-mean(result)/mean(base),better=sum(result[c]<base[c] for c in test))
    results=dict(total=len(pool),test=len(test),baseline=mean(base),groups={})
    if args.matched:
        same=read_data(args.matched)
        if len(same)!=15 or any(len(v)!=1 or c not in pool or v[0] not in data[c] for c,v in same.items()):
            raise SystemExit('Matched references must come from training data, one sample per character')
        results['matched']=compare(same)
        print('Matched',results['matched'],flush=True)
    sets=[]
    for seed in range(8):
        rng=np.random.default_rng(4096+seed)
        keys=rng.permutation(pool)
        sets.append([(str(c),[data[c][rng.integers(0,len(data[c]))]]) for c in keys])
    for size in sorted(set([k for k in (15,24,48,96,160) if k<len(pool)]+[len(pool)])):
        rows=[compare(dict(s[:size])) for s in sets]
        gains=[r['gain'] for r in rows]
        group=dict(runs=rows,mean=float(np.mean(gains)),low=min(gains),high=max(gains),meanDistance=float(np.mean([r['distance'] for r in rows])))
        results['groups'][str(size)]=group
        print('N',size,'mean/min/max',group['mean'],group['low'],group['high'],flush=True)
    results['full']=compare({c:data[c] for c in pool})
    print('Full',results['full'],flush=True)
    save(dest,results)
if __name__=='__main__':run()
