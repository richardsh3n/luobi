"""Prepare 15 vector handwriting samples for local SDT experiments."""
import argparse,os,sys,json
from pathlib import Path
import numpy as np
from scipy.spatial import cKDTree
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'HandFit'))
from train import read_data,sample
def make(data,letters,magnify,width):
    if len(letters)!=15 or len(set(letters))!=15 or any(k not in data for k in letters):
        raise ValueError('Provide exactly 15 different Chinese characters from this profile.')
    if not .70<=magnify<=1.25 or not .50<=width<=4:raise ValueError('Unexpected magnification or line width')
    grid=np.indices((64,64))[::-1].reshape(2,-1).T+.5
    distances=[]
    for k in letters:
        ink=(sample(data[k][0],1024)-.5)*magnify+.5
        distances.append(cKDTree(64*ink).query(grid)[0].reshape(64,64))
    return (255*np.clip(np.stack(distances)+.5-.5*width,0,1)).round().astype(np.uint8)
if __name__=='__main__':
    os.umask(0o077)
    parser=argparse.ArgumentParser()
    parser.add_argument('source',help='Profile .luobipen or preselected vector samples')
    parser.add_argument('letters',help='15 reference characters, one string or a UTF-8 .txt file')
    parser.add_argument('target',help='New .npy reference file')
    parser.add_argument('--magnify',type=float,default=1.08)
    parser.add_argument('--width',type=float,default=.88)
    args=parser.parse_args()
    letters=args.letters
    if letters.endswith('.txt'):letters=''.join(Path(letters).read_text(encoding='utf8').split())
    d=make(read_data(args.source),letters,args.magnify,args.width)
    with Path(args.target).open('xb') as output:np.save(output,d,allow_pickle=False)
