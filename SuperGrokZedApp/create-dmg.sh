#!/usr/bin/env bash
# Build SuperGrok-for-Zed.dmg from the stapled Export app.
set -euo pipefail

APP_DISPLAY="SuperGrok for Zed"
DMG_BASENAME="SuperGrok-for-Zed"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
APP_PATH="$BUILD_DIR/Export/$APP_DISPLAY.app"
STAGING="$BUILD_DIR/dmg-staging"
DMG_PATH="$BUILD_DIR/$DMG_BASENAME.dmg"

if ! command -v create-dmg &>/dev/null; then
  echo "ERROR: create-dmg not found. Install with: brew install create-dmg"
  exit 1
fi

if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: App not found at $APP_PATH"
  echo "Run ./build.sh and ./notarize.sh first."
  exit 1
fi

if ! xcrun stapler validate "$APP_PATH" 2>/dev/null; then
  echo "ERROR: App is not stapled. Run ./notarize.sh first."
  exit 1
fi

echo "=== Creating $DMG_BASENAME.dmg ==="
echo ""

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_PATH/Contents/Info.plist" 2>/dev/null || echo "0.1.0")

rm -rf "$STAGING" "$DMG_PATH" "$BUILD_DIR"/rw.*."$DMG_BASENAME".dmg 2>/dev/null || true
mkdir -p "$STAGING"
ditto --extattr --rsrc "$APP_PATH" "$STAGING/$APP_DISPLAY.app"

create-dmg \
  --volname "SuperGrok for Zed $VERSION" \
  --window-pos 200 120 \
  --window-size 540 340 \
  --icon-size 96 \
  --text-size 12 \
  --icon "$APP_DISPLAY.app" 135 165 \
  --hide-extension "$APP_DISPLAY.app" \
  --app-drop-link 405 165 \
  "$DMG_PATH" \
  "$STAGING"

rm -rf "$STAGING"

echo ""
echo "Verifying DMG..."
sleep 1
DMG_MOUNT=""
for _ in 1 2 3 4 5; do
  DMG_MOUNT=$(hdiutil attach "$DMG_PATH" -readonly -nobrowse 2>&1 \
    | grep -E '/Volumes/' \
    | tail -1 \
    | sed -E 's/^.*(\/Volumes\/.+)$/\1/' \
    | sed -E 's/ [0-9]+$//')
  if [ -n "$DMG_MOUNT" ] && [ -d "$DMG_MOUNT" ]; then
    break
  fi
  DMG_MOUNT=""
  sleep 1
done

if [ -z "$DMG_MOUNT" ] || [ ! -d "$DMG_MOUNT" ]; then
  echo "ERROR: Could not mount DMG"
  exit 1
fi

if [ ! -d "$DMG_MOUNT/$APP_DISPLAY.app" ]; then
  echo "ERROR: App missing inside DMG"
  hdiutil detach "$DMG_MOUNT" -quiet || true
  exit 1
fi

spctl --assess --verbose --type execute "$DMG_MOUNT/$APP_DISPLAY.app" 2>&1 || true
hdiutil detach "$DMG_MOUNT" -quiet || true

# Optional: staple the DMG itself (Apple supports this for some containers)
if xcrun stapler staple "$DMG_PATH" 2>/dev/null; then
  echo "Stapled ticket onto DMG."
else
  echo "Note: DMG staple skipped (app is stapled; Gatekeeper still works after copy)."
fi

echo ""
echo "=== DMG Ready ==="
echo "Path: $DMG_PATH"
echo "Size: $(du -sh "$DMG_PATH" | cut -f1)"
ls -lh "$DMG_PATH"
