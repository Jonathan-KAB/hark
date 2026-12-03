# Hark

A small, open source audio transcription app for macOS. Drop in an audio or video file, or talk into your mic, and get a timestamped transcript. **Everything runs on your Mac.** No audio is uploaded, and you don't need an account or an API key.

Hark uses Apple's on-device speech engine (`SpeechAnalyzer` / `SpeechTranscriber`, new in macOS 26), so there's no model to bundle and no third-party dependencies.

## Features

- **Transcribe files.** Supports audio (mp3, m4a, wav, aiff, flac, …) and video (mp4, mov, …). Drag and drop, or press ⌘O.
- **Live transcription from the microphone** (⌘R). In-progress words show up as you speak, and the recording is kept for playback (you can save it as .m4a).
- **Playback that follows the text.** A seek bar plays the audio, the current line is highlighted and stays in view, and clicking a timestamp jumps to that point. ⌘P plays or pauses; ⌥⌘← and ⌥⌘→ skip 5 seconds.
- **Edit the transcript.** Click a line to select it, which also moves the audio there, then type to fix the words. In the inspector you can set the speaker, nudge the start and end times (or snap them to the playhead), and split, merge, insert or delete lines. Every change can be undone with ⌘Z.
- **Qualitative coding.** Create colour-coded *codes* and apply them to lines. Applied codes show in a margin beside the text, and the Codes sidebar shows counts and filters the transcript to one code. Each line can also have a memo. Export the coded lines as CSV.
- **Projects.** ⌘S saves a `.hark` file with the transcript, codes, memos and a link to the audio. Mic recordings are saved next to the project file.
- **Dozens of languages.** The model for a language downloads automatically the first time you use it.
- **Timestamps** on every segment, plus **search** within the transcript.
- **Export** as plain text, timestamped text, SRT or WebVTT subtitles, JSON or CSV, with speakers included. Export and copy use the lines currently shown, so you can filter to one code or a search first.
- **Command-line tool** (`hark-cli`) for scripting and batch jobs.
- Fast: a 10-second clip transcribes in under a second on Apple silicon.

## Requirements

- macOS 26 or later
- Xcode or the Command Line Tools (`xcode-select --install`), with Swift 6.2+

## Build and run

```bash
git clone https://github.com/Jonathan-KAB/hark.git
cd hark
./scripts/build-app.sh
open dist/Hark.app
```

To install, copy `dist/Hark.app` into `/Applications`. The app is ad-hoc signed, so the first time you open it, right-click it and choose **Open**.

## Command line

```bash
dist/hark-cli interview.m4a                       # plain text to stdout
dist/hark-cli talk.mp4 --format srt --out talk.srt
dist/hark-cli lecture.mp3 --lang fr-FR --format json
dist/hark-cli --list-languages
```

Formats: `txt`, `timestamped`, `srt`, `vtt`, `json`, `csv`.

## Keyboard shortcuts

| | |
|---|---|
| ⌘O / ⌘R | Open file or project / record from mic |
| ⌘S / ⇧⌘S | Save project / Save As |
| ⌘P | Play / pause |
| ⌥⌘← / ⌥⌘→ | Skip back / forward 5 seconds |
| ⌥⌘↑ / ⌥⌘↓ | Previous / next line |
| ⇧⌘K / ⇧⌘M | Split at playhead / merge with next |
| ⇧⌘↩ / ⇧⌘⌫ | Insert line after / delete line |
| ⌥⌘N | New code (applied to the selected line) |
| ⌥⌘I | Show or hide the inspector |

## Project layout

```
Sources/
  HarkCore/    transcription engine (file and live mic) and exporters
  Hark/        SwiftUI app
  hark-cli/    command-line tool
scripts/
  build-app.sh   builds and bundles Hark.app
  make-icon.swift
```

## Roadmap ideas

- Optional Whisper backend (whisper.cpp / WhisperKit) for older macOS versions and more languages
- Automatic speaker detection (diarization)
- Word-level timings, so split points follow the exact word
- Code groups, and showing codes that overlap
- Batch queue for many files

Contributions are welcome. Open an issue or a PR.

## License

MIT. See [LICENSE](LICENSE).
