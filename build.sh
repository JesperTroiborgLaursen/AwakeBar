#!/bin/sh
# Builds AwakeBar.app and installs it to ~/Applications.
set -e
cd "$(dirname "$0")"

APP=build/AwakeBar.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
for ARCH in arm64 x86_64; do
    swiftc -O -parse-as-library -target "$ARCH-apple-macos14" \
        Sources/AwakeBar.swift -o "build/AwakeBar-$ARCH"
done
lipo -create build/AwakeBar-arm64 build/AwakeBar-x86_64 -output "$APP/Contents/MacOS/AwakeBar"
rm build/AwakeBar-arm64 build/AwakeBar-x86_64
codesign --force --sign - "$APP"

if [ "$1" = "zip" ]; then
    ditto -c -k --norsrc --keepParent "$APP" build/AwakeBar.zip
    echo "Zipped to build/AwakeBar.zip"
fi

if [ "$1" = "install" ]; then
    pkill -x AwakeBar 2>/dev/null || true
    rm -rf "$HOME/Applications/AwakeBar.app"
    cp -R "$APP" "$HOME/Applications/"
    open "$HOME/Applications/AwakeBar.app"
    echo "Installed to ~/Applications/AwakeBar.app"
fi
