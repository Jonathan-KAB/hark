#!/bin/bash
# Renders the main views to PNGs (no screen recording permission needed).
# Usage: scripts/snapshot.sh [output-dir]
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-$PWD/snapshots}"; mkdir -p "$OUT"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/interview.txt" <<'TXT'
Interviewer: Can you tell me about your first year on the job?

Participant 1: Honestly it was overwhelming. Nobody explained how the scheduling system worked, so I relied on my colleagues a lot.

Interviewer: How did management support you?

Participant 1: They didn't, really. I don't trust management to follow through on anything they promise.
TXT
textutil -convert docx "$WORK/interview.txt" -output "$WORK/interview.docx"
cupsfilter "$WORK/interview.txt" > "$WORK/interview.pdf" 2>/dev/null
grep -v '^typealias Document = HarkCore.Document' Sources/Hark/Common.swift > "$WORK/Common.swift"
swiftc -parse-as-library -module-name HarkCore -swift-version 5 -suppress-warnings \
  Sources/HarkCore/*.swift \
  $(ls Sources/Hark/*.swift | grep -v -e HarkApp.swift -e Common.swift) \
  "$WORK/Common.swift" Tests/snapshot/main.swift -o "$WORK/snapshot"
HARK_FIXTURES="$WORK" "$WORK/snapshot" "$OUT"
