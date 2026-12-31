#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build/live
folder=$(mktemp -d ../build/live/test.XXXXXXXX)
folder=$(cd "$folder" && pwd)
trap 'rm -rf "$folder"' EXIT
export LUOBI_TEST_INBOX="$folder/inbox" LUOBI_TEST_LINK="$(uuidgen)"
cp Sources/*.swift "$folder/"
sed -i '' 's/await self.takeShots(host)/await self.checkLive(host)/' "$folder/Main.swift"
xcrun swiftc -j 7 -D BRIDGE_TEST -D PREVIEW -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 "$folder"/*.swift Tests/LiveChecks.swift -o "$folder/run"
python3 Tests/LiveChecks.py "$folder" "$@"
