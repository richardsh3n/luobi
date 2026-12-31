#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../build/align
scratch=$(mktemp -d "$(cd ../build/align && pwd)/workspace.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
# Keep real startup, window style, toolbar, content, menu and file handling.
# Hide child windows, isolate preferences and never enumerate real port names.
python3 - "$scratch" <<'PY'
from pathlib import Path
import sys
dest=Path(sys.argv[1])
for f in Path("Sources").glob("*.swift"):
    text=f.read_text()
    if f.name=="Main.swift":
        assert 'await self.takeShots(host)' in text and 'let window=NSWindow(' in text
        text=text.replace('await self.takeShots(host)','await self.checkWorkspace(host)')
        text=text.replace('let window=NSWindow(','let window=HiddenCheckWindow(')
    if f.name=="StudioFiles.swift":
        text=text.replace('NSDocumentController.shared.noteNewRecentDocumentURL(target);','')
    if f.name=="Transport.swift":
        # Link the actual protocol and demo implementation only. The test
        # supplies a closed serial stub for the device-sheet picker.
        text=text[:text.index("final class SerialPort:")]+text[text.index("final class DemoPort:"):]
    (dest/f.name).write_text(text)
PY
xcrun swiftc -j 6 -D PREVIEW -D BRIDGE_TEST -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    "$scratch"/*.swift Tests/WorkspaceChecks.swift -o "$scratch/check"
# Optional stress run. Start a fresh hidden app for each pass, with no shared
# project, preferences, draft inbox or recovery file between runs.
runs="${LUOBI_WORKSPACE_RUNS:-1}"
[[ "$runs" =~ ^[1-9][0-9]*$ ]] || { echo "LUOBI_WORKSPACE_RUNS must be a positive integer" >&2; exit 2; }
for ((pass=1; pass<=runs; pass++)); do
    dir="$scratch/run-$pass"
    mkdir -p "$dir"/{home,tmp}
    echo "Workspace test $pass/$runs"
    if [[ "${LUOBI_DAILY_TEST:-0}" == 1 ]]; then
        HOME="$dir/home" CFFIXED_USER_HOME="$dir/home" TMPDIR="$dir/tmp" LUOBI_TEST_INBOX="$dir/inbox" \
            python3 Tests/DailyRestart.py "$scratch/check" "$dir"
        continue
    fi
    HOME="$dir/home" CFFIXED_USER_HOME="$dir/home" TMPDIR="$dir/tmp" LUOBI_TEST_INBOX="$dir/inbox" \
        "$scratch/check" --shots "$dir"
done
