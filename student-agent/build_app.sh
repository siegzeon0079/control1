#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
APP_DIR="$BUILD_DIR/ClassroomAgent.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
SDK_PATH="$(xcrun --show-sdk-path)"

echo "==> Building ClassroomAgent (Intel x86_64) for macOS 13+..."
mkdir -p "$MACOS_DIR"

swiftc \
  -O \
  -target x86_64-apple-macos13.0 \
  -sdk "$SDK_PATH" \
  -framework Cocoa \
  -framework Network \
  -framework ScreenCaptureKit \
  -framework CoreImage \
  -framework CoreGraphics \
  -framework ImageIO \
  -framework UniformTypeIdentifiers \
  -framework ApplicationServices \
  -framework IOKit \
  "$SCRIPT_DIR/Sources/ClassroomAgent/main.swift" \
  -o "$MACOS_DIR/ClassroomAgent"

cp "$SCRIPT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"
chmod +x "$MACOS_DIR/ClassroomAgent"

if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
  echo "==> Signing with identity: $SIGNING_IDENTITY"
  codesign --force --deep --options runtime --sign "$SIGNING_IDENTITY" "$APP_DIR"
else
  echo "==> Ad-hoc signing (set SIGNING_IDENTITY for Developer ID / MDM)"
  codesign --force --deep --sign - "$APP_DIR"
fi

codesign -dvv "$APP_DIR" 2>&1 | grep -E "Identifier|Signature|Authority" || true
echo "==> Built: $APP_DIR"
