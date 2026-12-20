#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_DEST="/Applications/Clipshelf.app"
BUILD_LOG="/tmp/clipshelf_install_build.log"

echo "Running Clipshelf unit tests..."
if sysctl -n hw.optional.arm64 2>/dev/null | grep -q 1; then
  (cd "$ROOT_DIR" && arch -arm64 swift test --filter ClipshelfTests)
else
  (cd "$ROOT_DIR" && swift test --filter ClipshelfTests)
fi

echo "Building universal Release Clipshelf.app..."
xcodebuild \
  -project "$ROOT_DIR/Clipshelf.xcodeproj" \
  -scheme Clipshelf \
  -configuration Release \
  -derivedDataPath "$ROOT_DIR/.build/xcode-derived" \
  CODE_SIGNING_ALLOWED=NO \
  build > "$BUILD_LOG" 2>&1

SIGN_ID="-"
if VALID_CERT=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application|Apple Development/ {print $2; exit}') && [[ -n "${VALID_CERT:-}" ]]; then
  SIGN_ID="$VALID_CERT"
fi

echo "Installing to $APP_DEST (signing with: $SIGN_ID)..."
pkill -x Clipshelf || true
sleep 0.4
rm -rf "$APP_DEST"
ditto "$ROOT_DIR/.build/xcode-derived/Build/Products/Release/Clipshelf.app" "$APP_DEST"

codesign --force --deep --sign "$SIGN_ID" \
  --entitlements "$ROOT_DIR/Resources/Clipshelf.entitlements" \
  --options runtime \
  "$APP_DEST"

codesign --verify --deep --strict "$APP_DEST"
touch "$APP_DEST"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DEST"
if sysctl -n hw.optional.arm64 2>/dev/null | grep -q 1; then
  arch -arm64 open -a "$APP_DEST"
else
  open -a "$APP_DEST"
fi
echo "Clipshelf installed and launched from $APP_DEST"
