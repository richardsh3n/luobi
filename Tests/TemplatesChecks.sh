#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build/templates ../qa/templates
xcrun swiftc -swift-version 5 Sources/{Model,Ink,Layout,Lab,Fields,Registration,Toolpath,Files,PaperScan,PlotDrawing,Templates}.swift Tests/TemplatesChecks.swift -o ../build/templates/run
../build/templates/run
