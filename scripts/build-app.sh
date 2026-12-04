#!/bin/bash
# Builds Pause.app, installs it to /Applications and launches it.
# Usage: scripts/build-app.sh [--no-install] [app launch args, e.g. -debugWorkSeconds 70]
set -euo pipefail
cd "$(dirname "$0")/.."

install=1
if [ "${1:-}" = "--no-install" ]; then install=0; shift; fi

scripts/test.sh
# Fail loudly instead of packaging an older binary when the build breaks.
if ! out=$(swift build -c release 2>&1); then
  echo "$out" | grep -E "error" | head -20
  echo "release build failed"; exit 1
fi
echo "$out" | grep -E "warning: |Build complete" || true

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
  SIGN_AS="$IDENTITY"
else
  echo "note: '$IDENTITY' certificate not found, signing ad-hoc (permissions reset on each build)"
  SIGN_AS="-"
fi
# Hardened runtime: other programs can't load code into Pause to borrow its camera permission.
codesign --force --options runtime --entitlements Resources/Pause.entitlements --sign "$SIGN_AS" "$APP"
echo "Built $APP"

[ $install -eq 1 ] || exit 0

DEST=/Applications/Pause.app
if [ -d "$DEST" ]; then
  existing=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$DEST/Contents/Info.plist" 2>/dev/null || true)
  if [ "$existing" != "local.pause.app" ]; then
    echo "$DEST belongs to a different app ($existing); not replacing it."; exit 1
  fi
  osascript -e 'tell application id "local.pause.app" to quit' >/dev/null 2>&1 || true
  # Only the installed Pause itself, nothing that merely mentions the path.
  pkill -f "^$DEST/Contents/MacOS/Pause( |\$)" || true
  # Wait for it to exit: a new copy quits on launch while another one is still running.
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -f "^$DEST/Contents/MacOS/Pause( |\$)" >/dev/null || break
    sleep 0.5
  done
  rm -rf "$DEST"
fi
cp -R "$APP" "$DEST"
open "$DEST" --args "$@"
echo "Installed and launched $DEST"
