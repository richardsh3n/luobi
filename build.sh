#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
dest="build"
if [ "$#" -ge 1 ]; then dest="$1";fi
mkdir -p "$dest"
stage="$(mktemp -d "$dest/.luobi-build.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/落笔.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp -R Resources/ "$app/Contents/Resources/"
cp -R Sources "$stage/"
if [ "$#" -ge 2 ] && [ "$2" = preview ]; then
    xcrun swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 -D PREVIEW -Onone -j 7 "$stage"/Sources/*.swift -o "$app/Contents/MacOS/Luobi"
else
    xcrun swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 -O -j 7 "$stage"/Sources/*.swift -o "$app/Contents/MacOS/Luobi"
fi
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
if [ -e "$dest/落笔.app" ]; then
    test "$(plutil -extract CFBundleIdentifier raw "$dest/落笔.app/Contents/Info.plist")" = studio.luobi.plotter
    mv "$dest/落笔.app" "$stage/previous.app"
fi
if ! mv "$app" "$dest/落笔.app"; then
    if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" "$dest/落笔.app";fi
    exit 1
fi
echo "$dest/落笔.app"
