#!/usr/bin/env bash
# Build + Developer ID deep-sign SuperGrok for Zed (includes nested Python).
set -euo pipefail

APP_DISPLAY="SuperGrok for Zed"
SCHEME="SuperGrokZedApp"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$PROJECT_DIR/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
EXPORT_DIR="$BUILD_DIR/Export"
ARCHIVE_PATH="$BUILD_DIR/$SCHEME.xcarchive"
APP_PATH="$EXPORT_DIR/$APP_DISPLAY.app"
ENTITLEMENTS="$PROJECT_DIR/SuperGrokZedApp/SuperGrokZedApp-Distribution.entitlements"
TEAM_ID="9QT6FF55Y2"

IDENTITY=$(security find-identity -v -p codesigning | grep -i "Developer ID Application" | head -1 | sed 's/.*"\(.*\)"/\1/')
if [ -z "$IDENTITY" ]; then
  echo "ERROR: No Developer ID Application certificate found."
  security find-identity -v -p codesigning
  exit 1
fi

echo "=== Build & Sign: $APP_DISPLAY ==="
echo "Identity: $IDENTITY"
echo ""

# Ensure connector tree exists before Xcode copies it in post-build.
echo "[1/6] Bundling Python connector..."
"$REPO_ROOT/scripts/bundle-connector.sh"

echo ""
echo "[2/6] Generating Xcode project..."
cd "$PROJECT_DIR"
xcodegen generate

echo ""
echo "[3/6] Archiving Release..."
rm -rf "$ARCHIVE_PATH" "$BUILD_DIR/DerivedData" "$EXPORT_DIR"
mkdir -p "$BUILD_DIR"

xcodebuild archive \
  -project "$PROJECT_DIR/SuperGrokZedApp.xcodeproj" \
  -scheme "$SCHEME" \
  -configuration Release \
  -archivePath "$ARCHIVE_PATH" \
  -destination "generic/platform=macOS" \
  -derivedDataPath "$BUILD_DIR/DerivedData" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="Developer ID Application" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  ENABLE_HARDENED_RUNTIME=YES \
  | tee "$BUILD_DIR/archive.log" | grep -E "(ARCHIVE|error:|warning:.*signing|\\*\\*)" || true

if [ ! -d "$ARCHIVE_PATH/Products/Applications/$APP_DISPLAY.app" ]; then
  echo "ERROR: Archive missing app. See $BUILD_DIR/archive.log"
  ls -la "$ARCHIVE_PATH/Products/Applications/" 2>/dev/null || true
  exit 1
fi

echo ""
echo "[4/6] Staging app from archive..."
mkdir -p "$EXPORT_DIR"
ditto "$ARCHIVE_PATH/Products/Applications/$APP_DISPLAY.app" "$APP_PATH"
rm -f "$APP_PATH/Contents/CodeResources"

sign_macho() {
  local path="$1"
  local use_entitlements="${2:-0}"
  if [ ! -e "$path" ]; then
    return 0
  fi
  # Skip pure scripts / non-Mach-O
  if ! file -b "$path" 2>/dev/null | grep -q "Mach-O"; then
    return 0
  fi
  if [ "$use_entitlements" = "1" ]; then
    codesign --force --options runtime --timestamp \
      --entitlements "$ENTITLEMENTS" \
      --sign "$IDENTITY" \
      "$path"
  else
    codesign --force --options runtime --timestamp \
      --sign "$IDENTITY" \
      "$path"
  fi
}

echo ""
echo "[5/6] Deep-signing nested binaries (Python, dylibs, .so)..."
# Deepest first: all Mach-O under connector, then other frameworks, then main executable, then bundle.
while IFS= read -r -d '' f; do
  sign_macho "$f" 0
done < <(find "$APP_PATH/Contents/Resources/connector" -type f -print0 2>/dev/null || true)

# Any other nested binaries (none expected)
while IFS= read -r -d '' f; do
  case "$f" in
    *"/Resources/connector/"*) continue ;;
    *"/MacOS/"*) continue ;;
  esac
  sign_macho "$f" 0
done < <(find "$APP_PATH" -type f -print0)

# Main executable + outer app last (with entitlements)
MAIN_BIN="$APP_PATH/Contents/MacOS/$APP_DISPLAY"
if [ -f "$MAIN_BIN" ]; then
  sign_macho "$MAIN_BIN" 1
fi
codesign --force --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" \
  --sign "$IDENTITY" \
  "$APP_PATH"

echo ""
echo "[6/6] Verifying signature..."
codesign --verify --deep --strict "$APP_PATH"
codesign -dvvv "$APP_PATH" 2>&1 | grep -E "Authority|Timestamp|TeamIdentifier|Identifier|Runtime" || true
echo ""
spctl --assess --verbose --type execute "$APP_PATH" 2>&1 || true

echo ""
echo "=== Build Complete ==="
echo "App: $APP_PATH"
echo "Size: $(du -sh "$APP_PATH" | cut -f1)"
echo ""
echo "Next: ./notarize.sh --profile PandyGig"
