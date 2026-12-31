#!/bin/bash
# In-process only. No serial driver, port discovery, defaults from the login
# account, installed app, UI, Bluetooth, PTY or external device is needed.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../build
run="$(mktemp -d "$(cd ../build && pwd)/writer-device.XXXXXXXX")"
trap 'rm -rf "$run"' EXIT
mkdir "$run"/{home,src,tmp}
export CFFIXED_USER_HOME="$run/home" HOME="$run/home" TMPDIR="$run/tmp"
cp Sources/{Model,Ink,Layout,Toolpath,Controller,Registration,Lab,Files,PaperScan,Fields}.swift Tests/WriterDeviceTests.swift "$run/src/"
# Compile the production protocol, excluding all implementations of real I/O.
sed -n '/^protocol PlotPort:/,/^}/p' Sources/Transport.swift > "$run/src/Protocol.swift"
xcrun swiftc -j 5 -swift-version 5 -module-cache-path "$run/modules" \
  "$run"/src/*.swift -o "$run/check"
"$run/check"
