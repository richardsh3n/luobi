#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
dir=../build/templates/legacy
mkdir -p "$dir"
xcrun swiftc -j 5 -swift-version 5 -target arm64-apple-macosx14.0 Sources/{Model,Ink,Layout,Toolpath,Registration,Lab,Files,PaperScan,Fields,LegacyProfile,DeviceArt,DeviceSettings}.swift Tests/LegacyChecks.swift -o "$dir/check"
"$dir/check" "$dir"
