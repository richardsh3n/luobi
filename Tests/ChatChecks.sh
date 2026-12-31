#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../qa/ChatChecks
tmp=$(mktemp -d ../qa/ChatChecks/check.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
export LUOBI_TEST_INBOX="$(cd "$tmp" && pwd)/inbox"
for file in Sources/*.swift; do
    if [[ "$file" != "Sources/Main.swift" ]];then cp "$file" "$tmp/";fi
done
xcrun swiftc -j 6 -D BRIDGE_TEST -swift-version 5 -target "$(uname -m)-apple-macosx14.0" "$tmp"/*.swift Tests/ChatChecks.swift -o "$tmp/check"
"$tmp/check" "$tmp"
