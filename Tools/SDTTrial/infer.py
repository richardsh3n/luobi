"""Local inference wrapper around dailenson/SDT, MIT. Works without CUDA.
The generated result is a set of pen paths, never a bitmap sent directly to a machine.
"""
from pathlib import Path
import sys,time,math,json
import os
sys.path.insert(0,str(Path(__file__).parent/'local'))
import numpy as np
import torch
import torch.nn.functional as F
from models import model as source
from models.model import SDT_Generator
torch.set_num_threads(5)
torch.manual_seed(12)
def greedy(x):
    logits=x[:,:3]
    token=logits.argmax(-1)
    code=(token[:,None]==torch.arange(3,device=x.device)[None,:]).to(x)
    which=x[:,3:23].argmax(-1,keepdim=True)
    return torch.cat([x[:,23:43].gather(1,which),x[:,43:63].gather(1,which),code],1)
source.get_seq_from_gmm=greedy

class Engine:
 def __init__(self,device):
  net=SDT_Generator().eval()
  weights=torch.load('weights/SDT.pth',weights_only=True,map_location='cpu',mmap=True)
  net.load_state_dict(weights,strict=True)
  self.net=net.to(device)
  a=np.load('weights/content.npz',allow_pickle=False)
  self.content=dict(zip(a['alphabet'],a['images']));self.device=device
 def img(self,raw):
  return torch.from_numpy(np.stack(raw)).float().to(self.device)[:,None]/255
 def attend(self,q,k,v,layer):
  b=q.shape[0]
  q=q.reshape(b,8,1,64)
  if k.shape[0]==1 and b>1 and q.device.type=='mps':
   # Materialise the batch dimension. Some MPS kernels read the wrong
   # sequence when a single K/V head set is broadcast across queries.
   k=k.expand(b,-1,-1,-1).contiguous()
   v=v.expand(b,-1,-1,-1).contiguous()
  y=F.scaled_dot_product_attention(q,k,v,dropout_p=0)
  return layer.out_proj(y.reshape(b,512))
 def layer(self,x,block,mem,cache):
  sa=block.self_attn
  q,k,v=F.linear(block.norm1(x),sa.in_proj_weight,sa.in_proj_bias).chunk(3,-1)
  if cache[0] is None:
   cache[0]=k.reshape(len(k),8,1,64);cache[1]=v.reshape(len(k),8,1,64)
  else:
   cache[0]=torch.cat([cache[0],k.reshape(len(k),8,1,64)],dim=2)
   cache[1]=torch.cat([cache[1],v.reshape(len(k),8,1,64)],dim=2)
  x=x+self.attend(q,cache[0],cache[1],sa)
  ca=block.multihead_attn
  if cache[2] is None:
   k,v=F.linear(mem,ca.in_proj_weight[512:],ca.in_proj_bias[512:]).chunk(2,-1)
   cache[2]=k.view(-1,8,64).permute(1,0,2).unsqueeze(0)
   cache[3]=v.view(-1,8,64).permute(1,0,2).unsqueeze(0)
  q=F.linear(block.norm2(x),ca.in_proj_weight[:512],ca.in_proj_bias[:512])
  x=x+self.attend(q,cache[2],cache[3],ca)
  return x+block.linear2(block.activation(block.linear1(block.norm3(x))))
 @torch.inference_mode()
 def decode(self,styles,text,limit=120,check=False):
  model=self.net
  images=self.img(styles)
  content=self.img([self.content[c] for c in text])
  memory=model.base_encoder(model.add_position(model.Feat_Encoder(images).flatten(2).permute(2,0,1)))
  mems=[model.writer_head(memory).flatten(0,1),model.glyph_head(memory).flatten(0,1)]
  seq=model.content_encoder(content).mean(0)
  decoders=[model.wri_decoder,model.gly_decoder]
  cache=[[[None,None,None,None] for _ in d.layers] for d in decoders]
  results=[]
  done=torch.zeros(len(text),dtype=torch.bool,device=self.device)
  for step in range(limit):
   hidden=model.add_position(seq,step=step)
   for j,dec in enumerate(decoders):
    for i,block in enumerate(dec.layers):hidden=self.layer(hidden,block,mems[j],cache[j][i])
    hidden=dec.norm(hidden)
   coords=greedy(model.EmbtoSeq(hidden))
   results.append(coords)
   seq=model.SeqtoEmb(coords)
   done|=coords[:,4]>0.5
   if step%12==11 and done.all().item():break
  a=torch.stack(results,dim=1)
  if check:
   ref=model.inference(images[None].expand(len(text),-1,-1,-1,-1).contiguous(),content,limit)
   # The reference pads the rest of the batch with zeroes after EOS.
   # Compare the actual token sequence through and including the first EOS.
   initial=ref[:,:a.shape[1]]
   stopped=initial[:,:,4]>.5
   active=(stopped.int().cumsum(dim=1)-stopped.int())==0
   diff=(initial-a).abs()[active].max().item()
   print('Compare with official decoder through EOS',diff,flush=True)
   assert diff<0.002,diff
  return a.cpu().numpy()
def paths(pred):
 lines=[];line=[[0.,0.]];p=np.zeros(2)
 for v in pred:
  if v[4]>.5:break
  p=p+v[:2];line.append(p.tolist())
  if v[3]>.5:lines.append(line);line=[]
 if line:lines.append(line)
 if not lines:return []
 pts=np.concatenate(lines);center=(pts.max(0)+pts.min(0))/2
 w=np.ptp(pts,axis=0).max()
 if not math.isfinite(w) or w<.2:return []
 return [((np.array(line)-center)*(.835/w)+.5).round(5).tolist() for line in lines if len(line)>=2]
def main():
 import argparse
 os.umask(0o077)
 parser=argparse.ArgumentParser(description='Isolated handwriting experiment. No device or application access.')
 parser.add_argument('references',help='15 different 64 by 64 writing samples, as a uint8 NumPy array. Dark ink, white background.')
 parser.add_argument('alphabet',help='A UTF-8 text file containing the characters to try.')
 parser.add_argument('output',help='New JSON file. The paths require manual review.')
 parser.add_argument('--mps',action='store_true',help='Experimental. Some PyTorch versions can vary between batches on MPS. Use the default CPU for comparisons.')
 parser.add_argument('--check',action='store_true',help='Compare prefill and first 16 steps on CPU against the original network.')
 args=parser.parse_args()
 dest=Path(args.output)
 if dest.exists():raise SystemExit('Output path already exists')
 styles=np.load(args.references,allow_pickle=False)
 if styles.dtype!=np.uint8 or styles.shape!=(15,64,64):
  raise SystemExit('Expected a uint8 array with shape (15, 64, 64)')
 device='mps' if args.mps and torch.backends.mps.is_available() else 'cpu'
 if args.check:
  ref=Engine('cpu')
  ref.decode(styles,'温机',16,check=True)
  del ref
 e=Engine(device)
 alphabet=''.join(dict.fromkeys(c for c in Path(args.alphabet).read_text(encoding='utf8') if not c.isspace()))
 missing=[c for c in alphabet if c not in e.content]
 if missing:raise SystemExit('Characters absent from the reference font: '+''.join(missing[:40]))
 if not alphabet:raise SystemExit('The character list is empty')
 result={}
 for index in range(0,len(alphabet),64):
  chars=alphabet[index:index+64]
  predictions=e.decode(styles,chars)
  result.update({c:paths(p) for c,p in zip(chars,predictions)})
  print('Decoded',len(result),'/',len(alphabet),device,flush=True)
 with dest.open('x',encoding='utf8') as handle:
  json.dump(result,handle,ensure_ascii=False,allow_nan=False,separators=(',',':'))
 print('Empty glyphs',sum(not p for p in result.values()))
if __name__=='__main__':main()
