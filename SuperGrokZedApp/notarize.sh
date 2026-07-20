#!/usr/bin/env bash
# Notarize stapled SuperGrok for Zed, then build DMG.
set -euo pipefail

APP_DISPLAY="SuperGrok for Zed"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
APP_PATH="$BUILD_DIR/Export/$APP_DISPLAY.app"
ZIP_PATH="$BUILD_DIR/SuperGrok-for-Zed.zip"
TEAM_ID="9QT6FF55Y2"

usage() {
  echo "Usage: $0 --profile KEYCHAIN_PROFILE"
  echo "   or: $0 --apple-id EMAIL --password APP_SPECIFIC_PASSWORD"
  echo ""
  echo "Example (same profile as PandyGig):"
  echo "  $0 --profile PandyGig"
  echo ""
  echo "Create a profile:"
  echo "  xcrun notarytool store-credentials \"PandyGig\" --apple-id EMAIL --team-id $TEAM_ID --password PASSWORD"
  exit 1
}

APPLE_ID=""
APPLE_ID_PASSWORD=""
NOTARY_PROFILE=""

while [[ $# -gt 0 ]]; do
  case $1 in
    --apple-id) APPLE_ID="$2"; shift 2 ;;
    --password) APPLE_ID_PASSWORD="$2"; shift 2 ;;
    --profile) NOTARY_PROFILE="$2"; shift 2 ;;
    --help|-h) usage ;;
    *) echo "Unknown option: $1"; usage ;;
  esac
done

if [ -z "$NOTARY_PROFILE" ] && { [ -z "$APPLE_ID" ] || [ -z "$APPLE_ID_PASSWORD" ]; }; then
  usage
fi

if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: App not found at $APP_PATH"
  echo "Run ./build.sh first."
  exit 1
fi

IDENTITY=$(security find-identity -v -p codesigning | grep -i "Developer ID Application" | head -1 | sed 's/.*"\(.*\)"/\1/')
if [ -z "$IDENTITY" ]; then
  echo "ERROR: No Developer ID Application certificate."
  exit 1
fi

ENTITLEMENTS="$PROJECT_DIR/SuperGrokZedApp/SuperGrokZedApp-Distribution.entitlements"

echo "=== Notarizing $APP_DISPLAY ==="
echo ""

# Ensure outer signature is current (build.sh should have deep-signed).
echo "[1/5] Re-signing outer app..."
rm -f "$APP_PATH/Contents/CodeResources"
codesign --force --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" \
  --sign "$IDENTITY" \
  "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

echo ""
echo "[2/5] Creating ZIP..."
rm -f "$ZIP_PATH"
ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"
echo "ZIP: $ZIP_PATH ($(du -sh "$ZIP_PATH" | cut -f1))"

echo ""
echo "[3/5] Submitting to Apple notary service..."
if [ -n "$NOTARY_PROFILE" ]; then
  xcrun notarytool submit "$ZIP_PATH" \
    --keychain-profile "$NOTARY_PROFILE" \
    --wait
else
  xcrun notarytool submit "$ZIP_PATH" \
    --apple-id "$APPLE_ID" \
    --password "$APPLE_ID_PASSWORD" \
    --team-id "$TEAM_ID" \
    --wait
fi

echo ""
echo "[4/5] Stapling ticket..."
xcrun stapler staple "$APP_PATH"
if ! xcrun stapler validate "$APP_PATH" 2>/dev/null; then
  echo "WARNING: Staple validation failed — retrying staple..."
  xcrun stapler staple "$APP_PATH"
  xcrun stapler validate "$APP_PATH"
fi

echo ""
echo "[5/5] Gatekeeper assess..."
spctl --assess --verbose --type execute "$APP_PATH"

echo ""
echo "=== Notarization Complete ==="
echo "Notarized app: $APP_PATH"
echo ""
"$PROJECT_DIR/create-dmg.sh"
