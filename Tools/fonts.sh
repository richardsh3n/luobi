#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
src="$1"
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
mkdir -p ../build/fonts
xcrun swiftc -parse-as-library -swift-version 5 -j 6 -O Sources/{Model,Ink,Layout,Toolpath,Registration,Lab,Files,PaperScan,Fields,HandTrace}.swift Tools/FontBuilder.swift -o ../build/fonts/make
../build/fonts/make "$src/LongCang-Regular.ttf" Resources/LuobiDaily.tsv &
a=$!
../build/fonts/make "$src/JasonHandwriting5.ttf" Resources/LuobiBallpoint.tsv &
b=$!
../build/fonts/make "$src/ZhiMangXing-Regular.ttf" Resources/LuobiRunning.tsv &
c=$!
wait "$a";wait "$b";wait "$c"
