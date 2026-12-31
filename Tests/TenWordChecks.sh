#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build
run="$(mktemp -d "$(cd ../build && pwd)/ten-word.XXXXXXXX")"
trap 'rm -rf "$run"' EXIT
mkdir "$run"/{home,tmp}
export HOME="$run/home" CFFIXED_USER_HOME="$run/home" TMPDIR="$run/tmp"
xcrun swiftc -j 5 -parse-as-library -swift-version 5 -module-cache-path "$run/modules" \
 Sources/{Model,Ink,Layout,Lab,Fields,Registration,Toolpath,Files,PaperScan,PlotDrawing,Templates,Overlap}.swift \
 Tests/TenWordChecks.swift -o "$run/check"
"$run/check" "$@"
