#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../build/align
scratch=$(mktemp -d ../build/align/hand.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
export LUOBI_TEST_INBOX="$(cd "$scratch" && pwd)/inbox"
for f in Sources/*.swift; do
    case "$f" in
        Sources/Main.swift) continue ;;
        *) cp "$f" "$scratch/" ;;
    esac
done
xcrun swiftc -j 6 -D BRIDGE_TEST -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    "$scratch"/*.swift Tests/HandPanelChecks.swift -o "$scratch/check"
"$scratch/check" "$scratch"
