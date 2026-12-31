#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../build
run="$(mktemp -d "$(cd ../build && pwd)/streamlined.XXXXXXXX")"
trap 'rm -rf "$run"' EXIT
mkdir "$run"/{home,src,tmp}
export CFFIXED_USER_HOME="$run/home" HOME="$run/home" TMPDIR="$run/tmp"
cp Sources/{Model,Ink,Layout,Toolpath,HardwareConfig,Controller,Registration,Lab,Files,PaperScan,Fields}.swift Tests/StreamlinedFlowChecks.swift "$run/src/"
{
  echo 'import Foundation'
  sed -n '/^protocol PlotPort:/,/^}/p; /^final class DemoPort:/,/^}/p' Sources/Transport.swift
} > "$run/src/Protocol.swift"
xcrun swiftc -j 5 -swift-version 5 -module-cache-path "$run/modules" \
  "$run"/src/*.swift -o "$run/check"
"$run/check"
