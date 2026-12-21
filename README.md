<p align="center">
  <img src="docs/header.svg" alt="Hark: transcribe and code interviews on your Mac" width="100%">
</p>

<p align="center">
  <a href="https://github.com/Jonathan-KAB/hark/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/Jonathan-KAB/hark?label=download"></a>
  <img alt="macOS 26 or later" src="https://img.shields.io/badge/macOS-26%2B-blue">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/github/license/Jonathan-KAB/hark"></a>
</p>

<p align="center">
  <b><a href="https://jonathan-kab.github.io/hark/">Website</a></b>
  &nbsp;·&nbsp; <a href="https://github.com/Jonathan-KAB/hark/releases/latest">Download</a>
  &nbsp;·&nbsp; <a href="#how-it-works">How it works</a>
  &nbsp;·&nbsp; <a href="#windows-and-linux-preview">Windows and Linux</a>
</p>

# Hark

**Transcribe and code interviews on your Mac. Free, open source and private.**

Hark is a qualitative analysis app for people who find the big tools (ATLAS.ti, NVivo, MAXQDA) more than they need. Bring in interviews, meetings, Word documents and PDFs, highlight what matters, code it, and see every quotation for a theme across your whole project. Recordings are transcribed on your Mac, and nothing is uploaded. That makes it a lot easier to get past an ethics review.

It works for a thesis with 20 interviews, and it works for tidying up the transcript of a single client meeting.

## How it works

1. **Bring material in.** Drop in audio or video files and they're transcribed one after another. Word (.docx), PDF, RTF and text files are split into paragraphs, and lines like `Interviewer: …` become speakers. You can also record a meeting live with ⌘R.
2. **Read and fix.** As the recording plays, the word being spoken is highlighted. Click any word to play from the moment it was said. Click a passage to select it and edit the text right there (Option-click a word while editing to play from it). The inspector holds the speaker, timings and a note. You can split, merge, insert and delete passages, and ⌘Z undoes anything.
3. **Label who's speaking.** Press **⌘1** (Ctrl+1 on Windows and Linux) to mark a passage as Speaker 1 and move to the next one, **⌘2** for Speaker 2, and so on. Shift-click to select a run of passages and label them all at once. If someone starts talking mid-passage, click where they start, split (⌥⌘K, or Ctrl+Alt+K) and label the new half. Rename speakers in the inspector to "Interviewer" or "Participant 3" when you're done.
4. **Code.** Highlight words → **⌘K** (Ctrl+K on Windows and Linux) → type a code name → **Return**. If the code doesn't exist yet, it's created. Your most recent codes appear as one-click chips while you have text selected. Coded text is tinted, and a margin lists the codes on each passage.
5. **Group codes into themes.** Choose **+ → New Group** in the sidebar, then drag codes onto it (or right-click a code → *Group*). A group's page has a description for the theme, its codes with counts, and every quotation under it. In the ⌘K picker you can choose which group new codes go into.
6. **See the themes.** Click a code in the sidebar to get its report: every quotation from every document, how many come from each document, a place to write the code's definition, and *Show in Context* links back to the source. The Overview shows your codebook and a code-by-document table, with a subtotal for each group.
7. **Write up.** Export a Word report (organised by group) with every quotation and its source (`Interview 3, 12:04, Participant 2` or `Policy.pdf, p. 4`), ready for an appendix. You can also export CSVs of quotations, the codebook and the code-document table, plus transcripts as text, subtitles (SRT/VTT) or JSON.

## Help that stays on your Mac

- **Code all search matches:** search for a word, then code every sentence that contains it, across all documents.
- **Similar passages:** in a code's report, find uncoded passages that *mean* something similar to what you've already coded. This uses on-device sentence embeddings and works on any Mac.
- **Key terms:** the words that stand out in a document compared with the rest of the project.
- **AI summaries and code suggestions:** uses Apple's on-device model, so it needs Apple Intelligence. Suggestions are always shown for review before anything is applied. Add your research question on the Overview page to focus them.

## Projects

⌘S (Ctrl+S on Windows and Linux) saves a `.hark` project, a readable JSON file. After the first save, Hark saves automatically every 30 seconds. Recordings made in Hark go in a `<Project> Media` folder next to the project file, and media paths are stored relative to the project, so you can move the whole folder. Projects from Hark 0.1 open and are upgraded automatically.

## Requirements

- macOS 26 or later (transcription uses Apple's on-device `SpeechAnalyzer`)
- To build: Xcode or the Command Line Tools (`xcode-select --install`), with Swift 6.2+
- Optional: Apple Intelligence, for AI summaries and code suggestions

## Download

Get the latest `Hark.zip` from [the website](https://jonathan-kab.github.io/hark/#download) or [Releases](https://github.com/Jonathan-KAB/hark/releases/latest), unzip it and drag **Hark** into your **Applications** folder. It runs on Apple silicon and Intel Macs.

Hark isn't notarized by Apple yet, so the first time you open it macOS will refuse. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the message about Hark. You only need to do this once.

After that, Hark keeps itself up to date. It checks for a new version once a day, shows you what's new, and with one click downloads it, checks it against the release's checksums and relaunches. You can also choose **Hark → Check for Updates…**, or turn off the automatic check in the same menu. The first time a new version opens, it lists what changed since the version you had, and **Hark → What's New in Hark** shows the notes for recent releases at any time.

## Windows and Linux (preview)

[`desktop/`](desktop) is Hark for Windows and Linux. It opens and saves the same `.hark` projects, so you can code on any system. It transcribes recordings on the computer with Whisper (nothing is uploaded), plays them back with the spoken word highlighted, and imports Word, OpenDocument, PDF and text files. It has coding, code groups, code and group pages, the overview, editing, labelling speakers, code all search matches, similar passages, the Word report and CSV export. Download the installer for your system from [the website](https://jonathan-kab.github.io/hark/#download) or the latest release. Once a day it checks for a new version and offers the right installer for your system (**☰ → Check for Updates…**), and after an update it shows what's changed (**☰ → What's New…**). See [desktop/README.md](desktop/README.md).

## Build from source

```bash
git clone https://github.com/Jonathan-KAB/hark.git
cd hark
./scripts/build-app.sh
open dist/Hark.app
```

To install your build, copy it into Applications with `cp -R dist/Hark.app /Applications/`. Use `ARCHS=arm64 ./scripts/build-app.sh` for a quicker build that only runs on Apple silicon.

To publish a release, run `./scripts/release.sh 0.3.0`. It sets the version, builds, zips the app and the command-line tool, and creates the GitHub release (it needs the `gh` command, signed in).

Run the tests with `./scripts/test.sh`. `./scripts/snapshot.sh` renders the main screens to PNGs in `snapshots/`, which helps when checking layout changes. It generates sample Word, PDF and audio files, then runs real workflows headlessly: importing, highlight-to-code, editing with quotations attached, split and merge, auto-coding, save and reload, migration from old projects, and transcription.

## Command line

`hark-cli` transcribes recordings, or converts documents into passages:

```bash
dist/hark-cli interview.m4a --format srt --out interview.srt
dist/hark-cli transcript.docx --format csv
dist/hark-cli --list-languages
```

Formats: `txt`, `timestamped`, `srt`, `vtt`, `json`, `csv`.

## Keyboard shortcuts

| | Mac | Windows and Linux |
|---|---|---|
| Code the selected words (or the whole passage) | ⌘K | Ctrl+K |
| Import | ⌘I | Ctrl+I |
| Record a meeting | ⌘R | — |
| New / open / save project | ⌘N / ⌘O / ⌘S | Ctrl+N / Ctrl+O / Ctrl+S |
| Save as | ⇧⌘S | Ctrl+Shift+S |
| Undo / redo | ⌘Z / ⇧⌘Z | Ctrl+Z / Ctrl+Shift+Z (or Ctrl+Y) |
| Overview | ⌘0 | Ctrl+0 |
| Previous / next passage | ⌥⌘↑ / ⌥⌘↓ | Ctrl+Alt+↑ / Ctrl+Alt+↓ |
| Split passage (at the cursor, or the playhead) / merge with next | ⌥⌘K / ⇧⌘M | Inspector buttons |
| Insert / delete passage | ⇧⌘↩ / ⇧⌘⌫ | Inspector buttons |
| Play or pause, skip 5 seconds | ⌘P, ⌥⌘← / ⌥⌘→ | Ctrl+P, Ctrl+Alt+← / Ctrl+Alt+→ |
| New code | ⌥⌘N | — |
| Show or hide the inspector | ⌥⌘I | Ctrl+Alt+I |
| Close the code picker | Esc | Esc |

In the code picker, ↑ and ↓ choose a code and Return (Enter) applies it, on every system.

Hark follows your system's light or dark appearance. To keep it one way, choose **View → Appearance** on a Mac, or **☰ → Appearance** on Windows and Linux. The Windows and Linux menu also works on systems that have no dark mode of their own.

## Project layout

```
Sources/
  HarkCore/   models, transcription engine, importers (Word/PDF/text), exporters, on-device assistant
  Hark/       SwiftUI app: project model, document editor, code reports, overview
  hark-cli/   command-line tool
Tests/harness/  headless workflow tests (run with scripts/test.sh)
Tests/snapshot/ renders screens to PNGs (run with scripts/snapshot.sh)
desktop/      Hark for Windows and Linux (Tauri + Svelte), same project format
scripts/      build-app.sh, release.sh, test.sh, test-desktop.sh, snapshot.sh, make-icon.swift
docs/         header image
```

## Roadmap ideas

- Code co-occurrence, and codes in more than one group
- Quotations that span several passages
- Automatic speaker detection (diarization)
- Inter-coder agreement for teams
- Image and survey data
- Faster transcription on Windows and Linux using the graphics card

Contributions are welcome. Open an issue or a PR.

## License

MIT. See [LICENSE](LICENSE).
