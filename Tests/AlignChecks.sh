#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build/align
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 Sources/{Model,Ink,Layout,Toolpath,HardwareConfig,Transport,Controller,Registration,Lab,Files,PaperScan,Fields,LegacyProfile,DeviceSettings,DeviceArt,DeviceView}.swift Tests/AlignChecks.swift -o ../build/align/check
../build/align/check
