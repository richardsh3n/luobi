#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build/templates/hand ../qa/templates/hand
xcrun swiftc -j 6 -O -swift-version 5 -target arm64-apple-macosx14.0 Sources/{Model,Ink,Layout,Lab,Registration,Fields,Toolpath,PaperScan,Files,HandSample}.swift Tests/HandSampleChecks.swift -o ../build/templates/hand/check
../build/templates/hand/check ../qa/templates/hand
