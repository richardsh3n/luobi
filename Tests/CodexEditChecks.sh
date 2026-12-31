#!/bin/bash
# No network unless invoked with --online. Only the fixed synthetic fixture
# below is ever used for this optional, one-request integration check.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build/codex-edit
tmp=$(mktemp -d ../build/codex-edit/check.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
export LUOBI_TEST_INBOX="$(cd "$tmp" && pwd)/inbox"
for file in Sources/*.swift;do
   [[ "$file" = "Sources/Main.swift" ]] || cp "$file" "$tmp/"
done
# Expose request status inside the isolated test app to avoid blindly clicking
# the send button again when an online response is late or unavailable.
sed -i '' 's/var codexRequest=""/var codexRequest="";var codexCheckState="unstarted"/' "$tmp/Studio.swift"
sed -i '' -e 's/paperProof=false;job=task$/paperProof=false;job=task;s.codexCheckState="waiting"/' -e 's/job=nil;review=result;compare=view$/job=nil;review=result;compare=view;s.codexCheckState=result.changed.isEmpty ? "advice":"review"/' -e 's/job=nil;error=failure.localizedDescription$/job=nil;error=failure.localizedDescription;s.codexCheckState="error "+error/' "$tmp/CodexEdit.swift"
xcrun swiftc -j 7 -D BRIDGE_TEST -swift-version 5 -target arm64-apple-macosx14.0 "$tmp"/*.swift Tests/CodexEditChecks.swift -o "$tmp/check"
"$tmp/check" "$@"
