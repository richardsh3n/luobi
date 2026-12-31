#!/usr/bin/env python3
"""Small-data adaptation for single-line writing. Only local vector data.
Inputs: map of Unicode characters to variants, and strokes from Faces.swift.
Training has no network/dependency on a generative model. Consult README.md.
"""
import argparse, hashlib, json, math
from collections import Counter, defaultdict
from pathlib import Path
import numpy as np
import torch
from torch import nn

torch.set_num_threads(4)
N=96
D=16
BOUND=.14
def split(c):
    bucket = int.from_bytes(hashlib.sha256(('luobi-v1-'+c).encode()).digest()[:2], 'big')%10
    return 'test' if bucket<=1 else 'valid' if bucket<=3 else 'train'
def sample(g,n=N):
    """Uniform distances along ink only. Do not draw connections between strokes."""
    a=np.concatenate([p[:-1] for p in g if len(p)>1])
    b=np.concatenate([p[1:] for p in g if len(p)>1])
    length=np.sqrt(np.square(b-a).sum(-1))
    end=length.cumsum()
    if end[-1]<1e-7: raise ValueError('degenerate path')
    pos=(np.arange(n)+.5)*end[-1]/n
    i=end.searchsorted(pos)
    return b[i]-(b[i]-a[i])*((end[i]-pos)/np.maximum(1e-9,length[i]))[:,None]
def features(g,p):
    pts=np.concatenate(g)
    lo,hi=pts.min(0),pts.max(0)
    x,y=(2*p-1).T
    w,h=np.clip((hi-lo-.74)*3,-1,1)
    cx,cy=np.clip((hi+lo-1)*5,-1,1)
    z=np.ones_like(x)
    return np.stack([z,x,y,x*y,x*x,y*y,z*cx,z*cy,z*w,z*h,x*w,y*h,x*h,y*w,x**3,y**3],-1)
def sampled(face,data):
    xp={c:sample(face[c]) for c in data}
    fs={c:features(face[c],p) for c,p in xp.items()}
    labels=[];parts=[];xx=[];f=[];y=[]
    for c in sorted(data):
        for g in data[c]:
            labels.append(c);parts.append(split(c));xx.append(xp[c]);f.append(fs[c]);y.append(sample(g))
    return np.array(labels),np.array(parts),*[torch.tensor(np.stack(a),dtype=torch.float32) for a in (xx,f,y)]
class Warp(nn.Module):
    def __init__(self,hidden=0):
        super().__init__();self.hidden=hidden
        self.out=nn.Linear(hidden or D,2,bias=False)
        self.inner=nn.Linear(D,hidden,bias=False) if hidden else nn.Identity()
        nn.init.zeros_(self.out.weight)
    def forward(self,f):
        v=self.inner(f)
        return BOUND*torch.tanh(self.out(torch.tanh(v) if self.hidden else v))
    def params(self):
        return dict(version=1,hidden=self.hidden,inner=self.inner.weight.flatten().tolist() if self.hidden else [],
                    output=self.out.weight.flatten().tolist())
def distances(a,b):
    d=torch.cdist(a,b,p=2)
    return d.amin(2),d.amin(1)
def fit(items,hidden=0,full=False,steps=300):
    torch.manual_seed(129)
    c,part,x,f,y=items
    net=Warp(hidden)
    ids=np.arange(len(c)) if full else np.flatnonzero(part=='train')
    if not len(ids):raise ValueError('Need training characters')
    # All occurrences of a character share one total unit of training weight.
    count=Counter(c[ids])
    weight=torch.tensor([1/count[c[i]] for i in ids],dtype=torch.float64)
    optim=torch.optim.AdamW(net.parameters(),lr=.022 if hidden else .044,weight_decay=.008)
    sched=torch.optim.lr_scheduler.CosineAnnealingLR(optim,T_max=steps,eta_min=.001)
    for it in range(steps):
        batch=ids[torch.multinomial(weight,40,replacement=True).numpy()]
        a,b=x[batch],y[batch]
        delta=net(f[batch])
        p=a+delta
        l,r=distances(p,b)
        # Smooth L1-like symmetric centre-line distance with a weak identity
        # prior. A short narrow glyph is not forced into a full-size square.
        loss=((l.square()+.00009).sqrt().mean()+(r.square()+.00009).sqrt().mean())*.5
        loss=loss+.43*delta.square().sum(-1).mean()+.32*(p.mean(1)-b.mean(1)).square().sum(-1).mean()
        loss=loss+.25*(p.std(1)-b.std(1)).square().sum(-1).mean()
        optim.zero_grad(set_to_none=True)
        loss.backward();optim.step();sched.step()
    return net
@torch.no_grad()
def apply(face,net):
    warped={}
    for c,g in face.items():
        p=np.concatenate(g)
        mapped=p+net(torch.tensor(features(g,p),dtype=torch.float32)).numpy()
        out=np.split(mapped,np.cumsum([len(line) for line in g])[:-1])
        warped[c]=[line.tolist() for line in out]
    return warped
def metric(face,data,group):
    """Mean symmetric Euclidean closest-point distance, not an OCR/identity score.
    Re-sample the deformed geometry so point spacing cannot skew evaluation.
    Each character gets equal weight regardless of how often it occurs.
    """
    pred=[];truth=[];labels=[]
    for c in sorted(data):
        if split(c)!=group:continue
        if not face.get(c):raise ValueError('No prediction for '+c)
        for v in data[c]:
            pred.append(sample(face[c],192));truth.append(sample(v,192));labels.append(c)
    if not labels:raise ValueError('No comparison characters')
    left,right=distances(torch.tensor(np.stack(pred)),torch.tensor(np.stack(truth)))
    err=(left.mean(1)+right.mean(1)).numpy()*.5
    return {c:float(err[np.array(labels)==c].mean()) for c in sorted(set(labels))}
def read_data(path):
    raw=json.loads(Path(path).read_text())
    if 'glyphs' in raw:
        return {c:[[[[p['x'],p['y']] for p in line] for line in v] for v in variants] for c,variants in raw['glyphs'].items() if 0x3400<=ord(c[0])<=0x9fff}
    return raw
def mean(scores):
    return float(np.mean(list(scores.values())))
def save(path,data):
    path.write_text(json.dumps(data,ensure_ascii=False,allow_nan=False,separators=(',',':')))
    path.chmod(0o600)
def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('examples');parser.add_argument('faces');parser.add_argument('dest')
    parser.add_argument('--sdt',help='Optional predictions, evaluated once on held-out characters')
    parser.add_argument('--rounds',default=250,type=int)
    args=parser.parse_args()
    p=Path(args.dest);p.mkdir(exist_ok=True,parents=True)
    data=read_data(args.examples);fonts=json.loads(Path(args.faces).read_text())
    data={c:x for c,x in data.items() if all(c in f for f in fonts.values())}
    assert len(data)>=30,'For fewer than 30 different characters, use the built-in fit'
    counts={s:dict(letters=sum(split(c)==s for c in data),samples=sum(len(data[c]) for c in data if split(c)==s)) for s in ['train','valid','test']}
    print(counts,flush=True)
    results={};candidates={}
    for name in ['kai','line','pen','cursive']:
        base=fonts[name];items=sampled(base,data)
        key=mean(metric(base,data,'valid'))
        print(name,'unadapted validation',round(100*key,4),flush=True)
        results[name]={'unadapted':key}
        for hidden in [0,16]:
            net=fit(items,hidden,steps=args.rounds)
            shape=apply(base,net)
            score=mean(metric(shape,data,'valid'))
            print(name,hidden,'learned validation',round(100*score,4),flush=True)
            candidates[(name,hidden)]=(score,net)
            results[name][str(hidden)]=score
    # Prefer the lower-complexity model when differences are marginal.
    key=min(candidates,key=lambda k:candidates[k][0]+(0.00012 if k[1] else 0))
    name,hidden=key
    base=fonts[name];chosen=candidates[key][1];adapted=apply(base,chosen)
    print('Chosen',name,hidden,flush=True)
    save(p/'split-model.json',chosen.params());save(p/'split-paths.json',adapted)
    test={'base':metric(base,data,'test'),'personal':metric(adapted,data,'test')}
    if args.sdt:test['sdt']=metric(json.loads(Path(args.sdt).read_text()),data,'test')
    for n,s in test.items():print('held-out',n,len(s),mean(s),flush=True)
    a,b=[np.array(list(test[k].values())) for k in ('base','personal')]
    rng=np.random.default_rng(29)
    ix=rng.integers(0,len(a),(5000,len(a)))
    summary={'counts':counts,'base':name,'hidden':hidden,'validation':results,
          'test':{n:mean(s) for n,s in test.items()},'charactersImproved':int((a>b).sum()),
          'gain':1-b.mean()/a.mean(),'gainInterval':np.quantile(1-b[ix].mean(1)/a[ix].mean(1),[.025,.975]).tolist(),
          'rounds':args.rounds}
    print(json.dumps(summary,ensure_ascii=False),flush=True)
    save(p/'stats.json',summary);save(p/'holdout.json',test)
    # Freeze the selection BEFORE fitting a deployment copy on every character.
    deployed=fit(sampled(base,data),hidden,full=True,steps=args.rounds)
    save(p/'model.json',deployed.params());save(p/'warped.json',apply(base,deployed))
    save(p/'baseline.json',base)
if __name__=='__main__':main()
