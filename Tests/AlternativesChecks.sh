#!/bin/bash
# Run without arguments for reproducible fixtures, or pass a local .luobipen.
# Never launches a window, reads a clipboard, or opens a device.
set -euo pipefail
if (( $# > 1 )); then printf 'usage: %s [local.luobipen]\n' "$0" >&2; exit 2; fi
if [[ $# == 1 && "$1" != /* && -f "$1" ]]; then set -- "$PWD/$1"; fi
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
base="$(cd .. && pwd)/qa/alt_tests"
mkdir -p "$base"
scratch="$(mktemp -d "$base/check.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home" TMPDIR="$scratch/tmp/"
export CLANG_MODULE_CACHE_PATH="$base/modules" SWIFT_MODULECACHE_PATH="$base/modules"
export LUOBI_TEST_INBOX="$scratch/inbox"
mkdir -p "$HOME" "$TMPDIR" "$scratch/src"
ulimit -c 0
# Keep the compiler inputs stable while the GUI and book are being edited.
cp \
    Sources/{Model,Ink,Layout,Fields,Lab,Files,Registration,Toolpath,PaperScan,PlotDrawing,Overlap,Templates,Studio,StudioFiles,PersonalFile,ReportImport,Bridge,Controller,Transport,LegacyProfile,WriterFit,LiveLink,ChatPanel,CodexEdit,Assistant,Theme}.swift \
    Tests/AlternativesChecks.swift "$scratch/src/"
xcrun --no-cache swiftc -j 5 -swift-version 5 -parse-as-library -O -D BRIDGE_TEST -target "$(uname -m)-apple-macosx14.0" \
    "$scratch/src/"*.swift -o "$scratch/check"
"$scratch/check" "$scratch" "$@"
