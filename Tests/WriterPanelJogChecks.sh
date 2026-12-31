#!/bin/bash
# The binary links only PlotPort and DemoPort. No hardware driver, serial
# discovery, application bundle or the signed-in account's settings are used.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../qa/WriterPanelJogChecks
out="$(cd ../qa/WriterPanelJogChecks && pwd)"
run="$(mktemp -d "$out/test.XXXXXXXX")"
trap 'python3 -c "import shutil,sys;shutil.rmtree(sys.argv[1])" "$run"' EXIT
mkdir "$run"/{home,tmp}
export CFFIXED_USER_HOME="$run/home" HOME="$run/home" TMPDIR="$run/tmp"
{
    echo 'import Foundation'
    sed -n '/^protocol PlotPort:/,/^}/p; /^final class DemoPort:/,/^}/p' Sources/Transport.swift
} > "$run/VirtualTransport.swift"
xcrun swiftc -j 6 -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$run/modules" "$run/VirtualTransport.swift" \
    Sources/{Model,Ink,Layout,Toolpath,HardwareConfig,Controller,Registration,Lab,Files,PaperScan,Fields,LegacyProfile,DeviceSettings,DeviceArt,DeviceView}.swift \
    Tests/WriterPanelJogChecks.swift -o "$run/check"
"$run/check" "$out"
