#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="Trackey.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -swift-version 5 -O trackey.swift -o "$APP/Contents/MacOS/Trackey"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "built $APP"
