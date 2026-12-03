#!/bin/bash
# Builds Pause.app, installs it to /Applications and launches it.
# Usage: scripts/build-app.sh [--no-install] [app launch args, e.g. -debugWorkSeconds 70]
set -euo pipefail
cd "$(dirname "$0")/.."

install=1
if [ "${1:-}" = "--no-install" ]; then install=0; shift; fi

scripts/test.sh
swift build -c release 2>&1 | grep -E "error|warning: |Compiling|Build complete" | grep -v "^$" || true
[ -x .build/release/Pause ] || { echo "release build failed"; exit 1; }

APP=build/Pause.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Pause "$APP/Contents/MacOS/Pause"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
  rm -rf build/AppIcon.iconset
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/Sounds/*.wav "$APP/Contents/Resources/"
# Sign with the local "Pause Local Signing" certificate when it exists, so every build keeps the same
# identity and macOS remembers permissions (camera). Falls back to ad-hoc signing.
IDENTITY="Pause Local Signing"
if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "note: '$IDENTITY' certificate not found, signing ad-hoc (permissions reset on each build)"
  codesign --force --sign - "$APP"
fi
echo "Built $APP"

[ $install -eq 1 ] || exit 0

DEST=/Applications/Pause.app
if [ -d "$DEST" ]; then
  existing=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$DEST/Contents/Info.plist" 2>/dev/null || true)
  if [ "$existing" != "local.pause.app" ]; then
    echo "$DEST belongs to a different app ($existing); not replacing it."; exit 1
  fi
  osascript -e 'tell application id "local.pause.app" to quit' >/dev/null 2>&1 || true
  pkill -f "$DEST/Contents/MacOS/Pause" || true
  rm -rf "$DEST"
fi
cp -R "$APP" "$DEST"
open "$DEST" --args "$@"
echo "Installed and launched $DEST"
