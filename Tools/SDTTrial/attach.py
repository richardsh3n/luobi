"""Merge reviewed candidate pairs into a new profile, initially disabled."""
import argparse,json,os,math
from pathlib import Path
def read(src):
    if Path(src).stat().st_size>60*1024*1024:raise ValueError('File exceeds 60 MB')
    return json.loads(Path(src).read_text(encoding='utf8'))
def convert(g):
    if not 1<=len(g)<=64 or sum(map(len,g))>256:raise ValueError('Check number of strokes and points')
    if not all(len(s)>=2 and any(p!=s[0] for p in s) for s in g):raise ValueError('Incomplete stroke')
    if not all(0<=x<=1 and 0<=y<=1 and math.isfinite(x+y) for s in g for x,y in s):raise ValueError('Check coordinates')
    return [[dict(x=x,y=y) for x,y in s] for s in g]
def main():
    os.umask(0o077)
    parser=argparse.ArgumentParser()
    parser.add_argument('profile')
    parser.add_argument('index',help='Reviewed UTF-8 JSON map of character to two zero-based result-file indices')
    parser.add_argument('output',help='New .luobipen file, cannot overwrite a previous file')
    parser.add_argument('paths',nargs='+',help='Result JSON files from infer.py')
    a=parser.parse_args()
    profile=read(a.profile);pairs=read(a.index);raw=[read(k) for k in a.paths]
    if not profile.get('traits') or not profile.get('glyphs') or profile.get('version')!=1:raise ValueError('Please fit a personal profile first')
    options=profile['traits'].setdefault('alternatives',dict(forms={},picks={}))
    if not isinstance(options,dict):raise ValueError('Invalid candidate format')
    forms=options['forms']
    if not pairs:raise ValueError('The list of reviewed alternatives is empty')
    for ch,indices in pairs.items():
        if len(ch)!=1 or not 0x3400<=ord(ch)<=0x9fff or len(indices)!=2 or any(type(i)!=int or not 0<=i<len(raw) for i in indices):raise ValueError('Invalid indices for '+ch)
        if ch in forms or ch in profile['glyphs']:raise ValueError('Refusing to replace a stored character '+ch)
        glyphs=[convert(raw[i][ch]) for i in indices]
        if glyphs[0]==glyphs[1]:raise ValueError('Identical forms for '+ch)
        forms[ch]=glyphs
    if len(forms)>512:raise ValueError('Limit of 512 candidate pairs')
    output=json.dumps(profile,ensure_ascii=False,allow_nan=False,separators=(',',':')).encode('utf8')
    if len(output)>60*1024*1024:raise ValueError('Profile exceeds 60 MB')
    with Path(a.output).open('xb') as dest:dest.write(output)
    print('Added',len(pairs),'unselected pairs, total',len(forms))
if __name__=='__main__':main()
