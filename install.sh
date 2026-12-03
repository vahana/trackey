#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

DEST_DIR="${1:-/Applications}"
APP="Trackey.app"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "swiftc not found — install Xcode Command Line Tools first: xcode-select --install"
    exit 1
fi

STAGE="build"
rm -rf "$STAGE/$APP"
mkdir -p "$STAGE/$APP/Contents/MacOS"
swiftc -swift-version 5 -O trackey.swift -o "$STAGE/$APP/Contents/MacOS/Trackey"
cp Info.plist "$STAGE/$APP/Contents/Info.plist"
codesign --force --sign - "$STAGE/$APP"

mkdir -p "$DEST_DIR"
if [ ! -w "$DEST_DIR" ]; then
    echo "No write access to $DEST_DIR — try: ./install.sh \"$HOME/Applications\""
    exit 1
fi

if pgrep -f "$DEST_DIR/$APP/Contents/MacOS/Trackey" >/dev/null 2>&1; then
    echo "Trackey is running from $DEST_DIR — quit it from the menu bar, then rerun."
    exit 1
fi

rm -rf "$DEST_DIR/$APP"
ditto "$STAGE/$APP" "$DEST_DIR/$APP"
xattr -dr com.apple.quarantine "$DEST_DIR/$APP" 2>/dev/null || true

echo "Installed: $DEST_DIR/$APP"
echo "Launch:    open \"$DEST_DIR/$APP\""
echo "Then allow Trackey in System Settings > Privacy & Security > Accessibility."
