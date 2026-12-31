#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p ../build
xcrun swiftc -swift-version 5 Sources/{Model,Ink,Layout,Toolpath,Transport,Controller,Registration,Lab,Files,PaperScan,Fields}.swift Tests/DeviceChecks.swift -o ../build/checkDevice
../build/checkDevice
python3 Tests/serial_pty.py ../build/checkDevice
python3 Tests/serial_pty.py ../build/checkDevice --stop
