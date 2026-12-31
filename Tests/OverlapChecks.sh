#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build/overlap
xcrun swiftc -j 4 -swift-version 5 -O Sources/{Model,Ink,Layout,Lab,Fields,Registration,Toolpath,Files,PaperScan,PlotDrawing,Templates,Overlap}.swift Tests/OverlapChecks.swift -o ../build/overlap/check
../build/overlap/check
