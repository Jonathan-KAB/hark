# Hark

A small, open source audio transcription app for macOS. Drop in an audio or video file, or talk into your mic, and get a timestamped transcript. **Everything runs on your Mac.** No audio is uploaded, and you don't need an account or an API key.

Hark uses Apple's on-device speech engine (`SpeechAnalyzer` / `SpeechTranscriber`, new in macOS 26), so there's no model to bundle and no third-party dependencies.

## Features

- **Transcribe files.** Supports audio (mp3, m4a, wav, aiff, flac, …) and video (mp4, mov, …). Drag and drop, or press ⌘O.
- **Live transcription from the microphone** (⌘R). In-progress words show up as you speak, and the recording is kept for playback (you can save it as .m4a).
- **Playback that follows the text.** A seek bar plays the audio, the current line is highlighted and stays in view, and clicking a timestamp jumps to that point. ⌘P plays or pauses; ⌥⌘← and ⌥⌘→ skip 5 seconds.
- **Dozens of languages.** The model for a language downloads automatically the first time you use it.
- **Timestamps** on every segment, plus **search** within the transcript.
- **Export** as plain text, timestamped text, SRT or WebVTT subtitles, or JSON. You can also copy the whole transcript.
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

Formats: `txt`, `timestamped`, `srt`, `vtt`, `json`.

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
- Speaker labels
- Batch queue for many files

Contributions are welcome. Open an issue or a PR.

## License

MIT. See [LICENSE](LICENSE).
