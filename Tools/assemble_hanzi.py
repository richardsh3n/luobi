"""Create the offline, human-readable stroke data. No third-party Python modules."""
import hashlib, json, pathlib, sys, tarfile, urllib.request
root = pathlib.Path(__file__).resolve().parent.parent / 'Resources'
archive = pathlib.Path(sys.argv[1] if len(sys.argv)>1 else 'hanzi-data.tgz')
if not archive.exists():
    urllib.request.urlretrieve('https://registry.npmjs.org/hanzi-writer-data/-/hanzi-writer-data-2.0.1.tgz',archive)
assert hashlib.sha256(archive.read_bytes()).hexdigest() == '72baf3d82b114e60d6e40ea05f24d2262a05cd39d544e2f322ba2fceb7beff15'
by_char = {}
with tarfile.open(archive,"r:gz") as f:
    for entry in f:
        p = pathlib.PurePosixPath(entry.name)
        if p.as_posix() in ['package/ARPHICPL.TXT','package/APL/english/ARPHICPL.TXT','package/APL/zh_CN.UTF-8/ARPHICPL.TXT']:
            dst = root / p.relative_to('package')
            dst.parent.mkdir(parents=True,exist_ok=True)
            dst.write_bytes(f.extractfile(entry).read())
        if p.suffix != '.json' or len(p.stem)!=1: continue
        med = json.load(f.extractfile(entry))['medians']
        assert len(med) and all(len(line)>0 for line in med)
        by_char[p.stem]='|'.join(' '.join('%s,%s'%tuple(pt) for pt in line) for line in med)
with (root/'PenKai.tsv').open('w',encoding='utf8') as outf:
    outf.write('# PenKai - Arphic Public License - see ARPHICPL.TXT. Copyright (C) 1999 Arphic Technology Co., Ltd.\n')
    outf.write('# Modified 2026-12-29 for Luobi. hanzi-writer-data 2.0.1 / Make Me a Hanzi: kept only original medians, merged the JSON glyphs into a UTF-8 TSV. No coordinate changes. Freely redistributable under the same license, no warranty.\n')
    for key,line in sorted(by_char.items()):
        outf.write(key+'\t'+line+'\n')
print('Packaged',len(by_char),'characters.')
