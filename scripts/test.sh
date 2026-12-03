#!/bin/bash
# Headless tests: compiles the model + core into one binary with Tests/harness/main.swift,
# generates fixture files (text, Word, PDF, speech audio) and runs real workflows.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/interview.txt" <<'TXT'
Interviewer: Can you tell me about your first year on the job?

Participant 1: Honestly it was overwhelming. Nobody explained how the scheduling system worked, so I relied on my colleagues a lot.

Interviewer: How did management support you?

Participant 1: They didn't, really. I don't trust management to follow through on anything they promise.
TXT
textutil -convert docx "$WORK/interview.txt" -output "$WORK/interview.docx"
cupsfilter "$WORK/interview.txt" > "$WORK/interview.pdf" 2>/dev/null
say -o "$WORK/speech.aiff" "Hark is an open source app for qualitative research."

# One module, so the app's `typealias Document = HarkCore.Document` isn't needed.
grep -v '^typealias Document = HarkCore.Document' Sources/Hark/Common.swift > "$WORK/Common.swift"
swiftc -parse-as-library -module-name HarkCore -swift-version 5 -suppress-warnings \
  Sources/HarkCore/*.swift \
  $(ls Sources/Hark/*.swift | grep -v -e HarkApp.swift -e Common.swift) \
  "$WORK/Common.swift" Tests/harness/main.swift -o "$WORK/harness"
HARK_FIXTURES="$WORK" "$WORK/harness"
