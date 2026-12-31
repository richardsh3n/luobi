#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../qa/JogPadChecks
tmp=$(mktemp -d ../qa/JogPadChecks/check.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -j 6 -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    Sources/{Model,Ink,Layout,Toolpath,HardwareConfig,Transport,Controller,Registration,Lab,Files,PaperScan,Fields,LegacyProfile,DeviceSettings,DeviceArt,DeviceView}.swift \
    Tests/JogPadChecks.swift -o "$tmp/check"
"$tmp/check"
