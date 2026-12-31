#!/bin/bash
# Offline research path. Native refit in the app does not need Python.
set -eo pipefail
umask 077
if [[ $# -ne 2 || -z "$1" || -z "$2" ]]; then
    echo 'Usage: [PYTHON=/path/to/venv/bin/python] bash Tools/HandFit/refit.sh <input.luobipen> <new-output-folder>' >&2
    exit 2
fi
if [ -z "$PYTHON" ]; then PYTHON=python3; fi
set -u
PYTHON="$(command -v "$PYTHON")"
case "$PYTHON" in /*) ;; *) PYTHON="$PWD/$PYTHON";; esac
src="$1"; out="$2"
case "$src" in /*) ;; *) src="$PWD/$src";; esac
case "$out" in /*) ;; *) out="$PWD/$out";; esac
cd "$(dirname "$0")/../.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export PYTHONDONTWRITEBYTECODE=1
"$PYTHON" - "$src" "$out" <<'PY'
import sys,json
from pathlib import Path
import numpy,torch
source,target=map(Path,sys.argv[1:])
if source.stat().st_size>60*1024*1024:
    raise SystemExit("Input exceeds 60 MB")
p=json.loads(source.read_text(encoding='utf8'))
if p.get('version')!=1 or not isinstance(p.get('glyphs'),dict):
    raise SystemExit("Expected an exported Luobi v1 handwriting profile")
chars=sorted(c for c in p['glyphs'] if len(c)==1 and 0x3400<=ord(c)<=0x9fff and p['glyphs'][c])
if not 30<=len(chars)<=2000:
    raise SystemExit("Use 30 to 2000 distinct Chinese characters for the research script")
if target.exists():
    raise SystemExit("Use a new destination. The chosen folder already exists.")
target.mkdir(mode=0o700,parents=True,exist_ok=False)
(target/'alphabet.txt').write_text(''.join(chars),encoding='utf8')
PY
xcrun swiftc -j 5 -swift-version 5 -parse-as-library Sources/{Model,Ink,Layout,Lab,Fields,Registration,Toolpath,Files,PaperScan,PlotDrawing,Templates}.swift Tools/HandFit/Faces.swift -o "$out/fit-faces"
"$out/fit-faces" "$out/alphabet.txt" "$out/faces.json"
"$PYTHON" Tools/HandFit/train.py "$src" "$out/faces.json" "$out"
"$PYTHON" - "$src" "$out" <<'PY'
import json,sys
from pathlib import Path
source,target=map(Path,sys.argv[1:])
read=lambda p:json.loads(p.read_text(encoding='utf8'))
f=read(source)
s=read(target/'stats.json')
alternatives=(f.get('traits') or {}).get('alternatives')
f['face']=s['base']
f['traits']=dict(count=sum(x['letters'] for x in s['counts'].values()),width=1,height=1,lean=0,slope=0,variation=f.get('variation',.28),base=s['base'],adjustment=read(target/'model.json'))
if alternatives:f['traits']['alternatives']=alternatives
dest=target/'refit.luobipen'
with dest.open('x',encoding='utf8') as handle:
    json.dump(f,handle,ensure_ascii=False,allow_nan=False,separators=(',',':'))
print('Profile written to',dest)
PY
