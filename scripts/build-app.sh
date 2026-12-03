#!/bin/bash
# Builds Hark.app (and the hark-cli binary) into ./dist
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
DIST="dist"
APP="$DIST/Hark.app"

echo "→ Building (${CONFIG})…"
swift build -c "$CONFIG" --product Hark
swift build -c "$CONFIG" --product hark-cli
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

echo "→ Assembling ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Hark" "$APP/Contents/MacOS/Hark"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/hark-cli" "$DIST/hark-cli"

if [ ! -f Resources/AppIcon.icns ]; then
  echo "→ Generating icon…"
  TMP="$(mktemp -d)"
  swift scripts/make-icon.swift "$TMP/icon.png"
  mkdir "$TMP/AppIcon.iconset"
  for s in 16 32 128 256 512; do
    sips -z $s $s "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$TMP/AppIcon.iconset" -o Resources/AppIcon.icns
  rm -rf "$TMP"
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "→ Signing (ad-hoc)…"
codesign --force --deep --sign - "$APP"
codesign --force --sign - "$DIST/hark-cli"

echo "✓ Built $APP"
echo "  Run:      open $APP"
echo "  Install:  cp -R $APP /Applications/"
