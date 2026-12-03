#!/bin/bash
# Builds Hark.app (and the hark-cli binary) into ./dist
# ARCHS="arm64 x86_64" (the default) makes universal binaries; ARCHS=arm64 is quicker.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
ARCHS="${ARCHS:-arm64 x86_64}"
DIST="dist"
APP="$DIST/Hark.app"
BINS="$(mktemp -d)"
trap 'rm -rf "$BINS"' EXIT

for ARCH in $ARCHS; do
  echo "→ Building ${ARCH} (${CONFIG})…"
  TRIPLE="${ARCH}-apple-macosx26.0"
  swift build -c "$CONFIG" --triple "$TRIPLE" --product Hark
  swift build -c "$CONFIG" --triple "$TRIPLE" --product hark-cli
  # Every architecture builds into the same folder, so copy each one out before the next.
  BIN="$(swift build -c "$CONFIG" --triple "$TRIPLE" --show-bin-path)"
  mkdir -p "$BINS/$ARCH"
  cp "$BIN/Hark" "$BIN/hark-cli" "$BINS/$ARCH/"
done

echo "→ Assembling ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create $(for a in $ARCHS; do echo "$BINS/$a/Hark"; done) -output "$APP/Contents/MacOS/Hark"
lipo -create $(for a in $ARCHS; do echo "$BINS/$a/hark-cli"; done) -output "$DIST/hark-cli"
cp Resources/Info.plist "$APP/Contents/Info.plist"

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
