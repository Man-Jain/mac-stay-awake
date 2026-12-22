#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_DIR="$ROOT_DIR/StayAwakeApp"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/StayAwake.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
HELPERS_DIR="$CONTENTS_DIR/Helpers"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "[build-app] Building StayAwake (Release)..."
if [[ -z "${SDKROOT:-}" ]] && ! xcode-select -p 2>/dev/null | grep -q "Xcode.app"; then
  if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
    export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
    echo "[build-app] Using SDKROOT=$SDKROOT (CommandLineTools without full Xcode)"
  fi
fi
swift build --package-path "$PKG_DIR" -c release

BIN_PATH="$PKG_DIR/.build/release/StayAwake"
FAN_HELPER_PATH="$PKG_DIR/.build/release/stay-awake-fan"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "[build-app] ERROR: Expected binary not found at $BIN_PATH" >&2
  exit 1
fi
if [[ ! -x "$FAN_HELPER_PATH" ]]; then
  echo "[build-app] ERROR: Expected helper not found at $FAN_HELPER_PATH" >&2
  exit 1
fi

echo "[build-app] Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$HELPERS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/StayAwake"
chmod +x "$MACOS_DIR/StayAwake"
cp "$FAN_HELPER_PATH" "$HELPERS_DIR/stay-awake-fan"
chmod +x "$HELPERS_DIR/stay-awake-fan"
cp "$PKG_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "[build-app] Generating AppIcon.icns..."
swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

echo "[build-app] Code signing (ad-hoc)..."
codesign --force --sign - "$HELPERS_DIR/stay-awake-fan"
codesign --force --deep --sign - "$APP_BUNDLE"

echo ""
echo "[build-app] Done: $APP_BUNDLE"
echo "  Run now:       open \"$APP_BUNDLE\""
echo "  Install app:   cp -R \"$APP_BUNDLE\" /Applications/StayAwake.app"
