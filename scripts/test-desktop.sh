#!/bin/bash
# Tests for the Windows/Linux app in desktop/:
#  - TypeScript project logic, including a round trip through the Mac app's Swift loader
#    when Swift is available
#  - the Rust importers (Word, OpenDocument, PDF, text)
#  - the interface itself, driven in Chromium and WebKit (needs Playwright's browsers)
#  - with --app: a smoke test of the packaged app (import, code, save, reopen, and with
#    HARK_MODELS_DIR set, transcribe a recording with ggml-base.bin from that folder)
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"; [ -n "${VITE:-}" ] && kill $VITE 2>/dev/null || true' EXIT

if command -v swiftc >/dev/null; then
  cat > "$WORK/loader.swift" <<'SWIFT'
import Foundation
@main struct Loader { static func main() throws {
    let args = CommandLine.arguments
    let file = try ProjectFile.load(Data(contentsOf: URL(fileURLWithPath: args[1])))
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
    try enc.encode(file).write(to: URL(fileURLWithPath: args[2]))
}}
SWIFT
  swiftc -parse-as-library -module-name HarkCore -swift-version 5 -suppress-warnings \
    Sources/HarkCore/*.swift "$WORK/loader.swift" -o "$WORK/loader"
  export HARK_SWIFT_LOADER="$WORK/loader"
fi
export HARK_TMP="$WORK"

cd desktop
echo "Project logic"
npm test > "$WORK/node.log" 2>&1 || { cat "$WORK/node.log"; exit 1; }
grep -E "^ℹ (pass|fail|skipped)" "$WORK/node.log"

echo "Importers"
(cd src-tauri && cargo test --lib --quiet 2>&1 | grep -E "test result|panicked|FAILED")

echo "Interface"
npx vite dev --port 1420 --strictPort > "$WORK/vite.log" 2>&1 &
VITE=$!
for _ in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:1420/ && break; sleep 0.2; done
node tests-ui/ui.mjs chromium | tail -1
node tests-ui/ui.mjs webkit | tail -1

if [ "${1:-}" = "--app" ]; then
  echo "Packaged app"
  npx tauri build --bundles app > "$WORK/build.log" 2>&1 || { tail -30 "$WORK/build.log"; exit 1; }
  cp tests/fixtures/interview.docx "$WORK/smoke.docx"
  # With HARK_MODELS_DIR naming a folder that holds ggml-base.bin, it also transcribes a recording.
  if [ -n "${HARK_MODELS_DIR:-}" ]; then cp tests/fixtures/speech.m4a "$WORK/speech.m4a"; export HARK_SMOKE_AUDIO="$WORK/speech.m4a"; fi
  HARK_SMOKE_TEST="$WORK/smoke.docx" src-tauri/target/release/bundle/macos/Hark.app/Contents/MacOS/hark
  [ -f "$WORK/smoke.docx.hark" ] && echo "  ✓ imports, codes, saves and reopens a project"
fi
