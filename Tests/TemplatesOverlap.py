"""Render the actual PDF and pen paths at the same A4 coordinates, then inspect.
Uses Python 3 + Pillow and Poppler. No private names or values required.
"""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess
from PIL import Image, ImageChops, ImageFilter
root=Path(__file__).resolve().parents[1]
out=root.parent/'qa'/'templates'
working=TemporaryDirectory(dir=out)
scratch=Path(working.name)
for file,target in [(root/'Resources'/'Engine.pdf','orig'),(out/'sample-ink.pdf','ink')]:
    subprocess.run(['pdftoppm','-scale-to-x','2100','-scale-to-y','2970','-gray',str(file),str(scratch/target)],check=True)
for tag in ['proof','lab-ink','cal-ink']:
    subprocess.run(['pdftoppm','-scale-to','1050','-png',str(out/(tag+'.pdf')),str(out/tag)],check=True)
for i in range(1,8):
    a=Image.open(scratch/f'orig-{i}.pgm').convert('L').point(lambda x:255 if x<245 else 0)
    b=Image.open(scratch/f'ink-{i}.pgm').convert('L').point(lambda x:255 if x<245 else 0)
    assert a.size==b.size==(2100,2970)
    coll=ImageChops.multiply(a,b).histogram()[255]
    near=ImageChops.multiply(a.filter(ImageFilter.MaxFilter(9)),b).histogram()[255]
    print('sheet',i,'ink pixels',b.histogram()[255],'overlap',coll,'within 0.4 mm',near)
    assert coll==0 and near==0
