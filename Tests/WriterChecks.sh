#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build/qa-fit
scratch=$(mktemp -d ../build/qa-fit/run.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
export LUOBI_TEST_INBOX="$(cd "$scratch" && pwd)/inbox"
for file in Sources/*.swift;do
    if [[ "$file" != "Sources/Main.swift" ]];then cp "$file" "$scratch/";fi
done
xcrun swiftc -j 6 -parse-as-library -D BRIDGE_TEST -O -swift-version 5 -target arm64-apple-macosx14.0 "$scratch"/*.swift Tests/WriterChecks.swift -o "$scratch/check"
"$scratch/check" "$scratch" "$@"
