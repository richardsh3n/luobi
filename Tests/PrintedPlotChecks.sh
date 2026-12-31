#!/bin/bash
# Only local geometry and temporary documents. No serial or app entry point.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build
run="$(mktemp -d "$(cd ../build && pwd)/preprint.XXXXXXXX")"
trap 'rm -rf "$run"' EXIT
mkdir -p "$run"/{home,tmp,src}
export HOME="$run/home" CFFIXED_USER_HOME="$run/home" TMPDIR="$run/tmp/"
cp Sources/{Model,Ink,Layout,Lab,Fields,Registration,Toolpath,Files,PaperScan}.swift Tests/PrintedPlotChecks.swift "$run/src/"
xcrun swiftc -j 5 -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" "$run"/src/*.swift -o "$run/check"
"$run/check" "$run"
