#!/bin/sh
# Builds AwakeBar.app and installs it to ~/Applications.
set -e
cd "$(dirname "$0")"

APP=build/AwakeBar.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
swiftc -O -parse-as-library -target arm64-apple-macos14 \
    Sources/AwakeBar.swift -o "$APP/Contents/MacOS/AwakeBar"
codesign --force --sign - "$APP"

if [ "$1" = "install" ]; then
    pkill -x AwakeBar 2>/dev/null || true
    rm -rf "$HOME/Applications/AwakeBar.app"
    cp -R "$APP" "$HOME/Applications/"
    open "$HOME/Applications/AwakeBar.app"
    echo "Installed to ~/Applications/AwakeBar.app"
fi
