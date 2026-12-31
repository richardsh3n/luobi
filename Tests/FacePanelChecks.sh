#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build/faces
xcrun swiftc -j 4 -swift-version 5 -target arm64-apple-macosx14.0 Sources/{Model,Ink,Layout,Toolpath,Registration,Lab,Files,PaperScan,Fields,Templates,PlotDrawing,Overlap,Controller,Transport,Studio,StudioFiles,PersonalFile,ReportImport,Bridge,LegacyProfile,Theme,FacePanel,LiveLink,ChatPanel,CodexEdit,WriterFit,Assistant}.swift Tests/FacePanelChecks.swift -o ../build/faces/check
../build/faces/check "$@"
