"""Convert only the exact inspected SDT Chinese content resource."""
import io, sys, os, pickle, hashlib
import numpy as np
from pathlib import Path
EXPECTED='374779cb759382e3c440c7d689ad280799c72b5d3ca9c63a7cb9b8efaa865047'
class Content(pickle.Unpickler):
    def find_class(self,module,name):
        keys={('numpy.core.multiarray','_reconstruct'):np._core.multiarray._reconstruct,('numpy','dtype'):np.dtype,('numpy','ndarray'):np.ndarray}
        if (module,name) in keys:return keys[(module,name)]
        raise pickle.UnpicklingError(module+'.'+name)
if __name__=='__main__':
    os.umask(0o077)
    if len(sys.argv)!=3:raise SystemExit('usage: pack_content.py Chinese_content.pkl content.npz')
    src,dest=map(Path,sys.argv[1:])
    if src.stat().st_size!=27982462:raise SystemExit('Unexpected input size')
    data=src.read_bytes()
    if hashlib.sha256(data).hexdigest()!=EXPECTED:raise SystemExit('This content file differs from the inspected edition. No data was loaded.')
    c=Content(io.BytesIO(data)).load()
    if len(c)!=6763 or not all(type(k) is str and len(k)==1 and type(a) is np.ndarray and a.shape==(64,64) and a.dtype==np.uint8 for k,a in c.items()):
        raise ValueError('Unexpected character data')
    with dest.open('xb') as stream:
        np.savez_compressed(stream,alphabet=np.array(list(c.keys())),images=np.stack(list(c.values())))
    print(len(c),'content characters converted')
