#!/bin/bash
# Compare the same test harness against the immutable snapshot or live tree.
# The only serial fd is the slave of an in-process, disposable openpty pair.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    --v100) sourceRoot=../jog/v100; tag=v100; shift;;
    --current) sourceRoot=.; tag=current; shift;;
    *) sourceRoot=.; tag=current;;
esac
case "${1:-}" in
    --quick|--full) scale=$1;shift;;
    *) scale=--full;;
esac
if (( $# )); then echo "Usage: bash Tests/JogLatency.sh [--v100|--current] [--quick|--full]" >&2; exit 2; fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../jog/bench
base="$(cd ../jog/bench && pwd)"
run="$(mktemp -d "$base/$tag.XXXXXXXX")"
export HOME="$run/home" CFFIXED_USER_HOME="$run/home" TMPDIR="$run/tmp/"
export CLANG_MODULE_CACHE_PATH="$base/modules" SWIFT_MODULECACHE_PATH="$base/modules"
mkdir -p "$HOME" "$TMPDIR" "$run/src"
ulimit -c 0
cp "$sourceRoot"/Sources/{Model,Ink,Layout,Toolpath,Transport,Controller,Registration,Lab,Files,PaperScan,Fields}.swift "$run/src/"
cp Tests/JogLatency.swift "$run/src/"
echo "BENCH $tag $scale  $run"
(cd "$run/src" && cksum Controller.swift Toolpath.swift Transport.swift JogLatency.swift) | tee "$run/sources.txt"
xcrun swiftc -j 5 -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" "$run/src/"*.swift -o "$run/bench"
(cd "$run" && ./bench "$scale") | tee "$run/results.txt"
