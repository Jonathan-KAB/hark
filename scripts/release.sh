#!/bin/bash
# Builds a universal release and publishes it on GitHub.
# usage: scripts/release.sh <version> [notes-file]     e.g. scripts/release.sh 0.3.0 notes.md
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?usage: scripts/release.sh <version> [notes-file]}"
NOTES="${2:-}"
TAG="v$VERSION"

if [ -n "$(git status --porcelain)" ]; then echo "Commit or stash your changes first." >&2; exit 1; fi
if git rev-parse "$TAG" >/dev/null 2>&1; then echo "$TAG already exists." >&2; exit 1; fi

# Version in Info.plist: short version, and a build number that always goes up.
BUILD=$(( $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" Resources/Info.plist) + 1 ))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Resources/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" Resources/Info.plist
# The Windows and Linux app reports the same version (CI sets it from the tag too).
sed -i '' -E "s/^  \"version\": \"[^\"]*\"/  \"version\": \"$VERSION\"/" desktop/src-tauri/tauri.conf.json
if [ -n "$(git status --porcelain Resources/Info.plist desktop/src-tauri/tauri.conf.json)" ]; then
  git commit -q -m "Version $VERSION" Resources/Info.plist desktop/src-tauri/tauri.conf.json
fi

./scripts/test.sh
./scripts/build-app.sh

OUT="dist/release"
rm -rf "$OUT"; mkdir -p "$OUT"
ditto -c -k --keepParent dist/Hark.app "$OUT/Hark.zip"
ditto -c -k dist/hark-cli "$OUT/hark-cli.zip"
(cd "$OUT" && shasum -a 256 Hark.zip hark-cli.zip > SHA256SUMS.txt)

git tag -a "$TAG" -m "Hark $VERSION"
git push -q
git push -q origin "$TAG"
if [ -n "$NOTES" ]; then
  gh release create "$TAG" "$OUT"/* --title "Hark $VERSION" --notes-file "$NOTES"
else
  gh release create "$TAG" "$OUT"/* --title "Hark $VERSION" --generate-notes
fi
