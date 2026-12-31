#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir -p ../build/align
scratch=$(mktemp -d ../build/align/reports.XXXXXX)
trap 'rm -rf "$scratch"' EXIT
export LUOBI_TEST_INBOX="$(cd "$scratch" && pwd)/inbox"
# The tests use a private named pasteboard and suppress recent-file registration.
for f in Sources/*.swift; do
    case "$f" in
    Sources/Main.swift) continue ;;
    Sources/StudioFiles.swift) sed 's/NSDocumentController.shared.noteNewRecentDocumentURL(url)//g' "$f" >"$scratch/StudioFiles.swift" ;;
    *) cp "$f" "$scratch/" ;;
    esac
done
xcrun swiftc -j 6 -D BRIDGE_TEST -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    "$scratch"/*.swift Tests/ReportImportChecks.swift -o "$scratch/check"
"$scratch/check"
