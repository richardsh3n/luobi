#!/bin/bash
# In-memory toolpath inspection only. This executable has no device transport.
set -euo pipefail
if (( $# > 2 )); then printf 'usage: %s [report.luobi [ink-only.pdf]]\n' "$0" >&2; exit 2; fi
args=()
for file in "$@"; do
    if [[ "$file" != /* && -f "$file" ]]; then file="$PWD/$file"; fi
    args+=("$file")
done
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
base="$(cd .. && pwd)/qa/ink_only"
mkdir -p "$base"
run="$(mktemp -d "$base/run.XXXXXXXX")"
trap 'rm -rf "$run"' EXIT
export HOME="$run/home" CFFIXED_USER_HOME="$run/home" TMPDIR="$run/tmp/"
export CLANG_MODULE_CACHE_PATH="$base/modules" SWIFT_MODULECACHE_PATH="$base/modules"
mkdir -p "$HOME" "$TMPDIR" "$run/src"
ulimit -c 0
cp Sources/{Model,Ink,Layout,Lab,Fields,Registration,Toolpath,Files,PaperScan,PlotDrawing,Templates,Overlap}.swift Tests/InkOnlyChecks.swift "$run/src/"
xcrun swiftc -j 5 -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" "$run/src/"*.swift -o "$run/check"
if (( $# )); then "$run/check" "${args[@]}"; else "$run/check"; fi
