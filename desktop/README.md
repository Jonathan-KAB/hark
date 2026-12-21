# Hark for Windows and Linux

A preview of Hark for Windows and Linux. It opens and saves the same `.hark` projects as Hark for Mac, so a project can move between computers, and between people on different systems.

## What it does today

- **Transcribe** recordings (MP3, M4A, WAV, FLAC, OGG, and the audio in MP4, MOV and MKV videos) on this computer with [Whisper](https://github.com/ggml-org/whisper.cpp). Nothing is uploaded. The first time, Hark asks which speech model to use and downloads it once: **Quick** (148 MB), **Balanced** (488 MB, recommended) or **Most accurate** (574 MB). Recordings are transcribed one after another, and you can keep working meanwhile. Change the model or language under **☰ → Speech Model…**.
- **Play back** a transcript: the word being spoken is highlighted, and clicking a word plays from the moment it was said. Transcripts made on a Mac play too, if their recording is next to the project file.
- **Import** Word (.docx), OpenDocument (.odt), PDF and text files. Each paragraph becomes a passage, and lines like `Interviewer: …` become speakers. The rules are the same as on the Mac, so a file splits the same way on every system.
- **Code:** highlight words, press **Ctrl+K**, type a code and press **Enter**. Recent codes appear as one-click buttons next to the highlighted words.
- **Label who's speaking:** press **Ctrl+1** to mark a passage as Speaker 1 and move to the next, **Ctrl+2** for Speaker 2, and so on. Shift-click to select a run of passages and label them together. If a new speaker starts mid-passage, click where they start, press **Ctrl+Alt+K** to split, and label the new half. Rename speakers in the inspector.
- **Code all search matches:** search (**Ctrl+F**), then **Code All Matches…** codes every sentence containing the word, across all documents.
- **Similar passages:** on a code's page, **Find Similar** lists passages that read like its quotations but aren't coded with it yet, found by meaning rather than matching words. It uses a small sentence model that runs on this computer. The first time, Hark asks which one to download: **English** (91 MB) or **Many languages** (480 MB, over 50 languages). Change it under **☰ → Similar Passages Model…**.
- **Group codes into themes:** each code and group has its own page with a definition or description, and every quotation, with *Show in Context*.
- **Overview:** your codebook and a code-by-document table, with a subtotal for each group.
- **Edit passages:** change the text (codes stay on their words), and split, merge, insert and delete passages. **Ctrl+Z** undoes any change.
- **Word report** of every quotation with its source (`Interview 3, 12:04, Participant 2` or `Policy.pdf, p. 4`), organised by group, ready for an appendix: for all codes (**Export → All Codes Report**), one code, or one group (**Report (Word)…** on its page).
- **Export** quotations and the codebook as CSV.
- **Light and dark:** follows your system, or choose one in the ☰ menu.
- **Updates:** once a day Hark checks for a new version. If there is one, it shows what's new and downloads the right installer for how you installed it (setup.exe, .msi, .deb, .rpm or AppImage). Choose **☰ → Check for Updates…** to check now, or turn off **Check Automatically** in the same menu. The first time a new version opens, it lists what changed since the version you had; **☰ → What's New…** shows the notes for recent releases at any time.

## Keyboard shortcuts

| | Windows and Linux | Mac (when built here) |
|---|---|---|
| Code the selected words (or the whole passage) | Ctrl+K | ⌘K |
| Import recordings and documents | Ctrl+I | ⌘I |
| New / open / save project | Ctrl+N / Ctrl+O / Ctrl+S | ⌘N / ⌘O / ⌘S |
| Save as | Ctrl+Shift+S | ⇧⌘S |
| Undo / redo | Ctrl+Z / Ctrl+Shift+Z (or Ctrl+Y) | ⌘Z / ⇧⌘Z |
| Overview | Ctrl+0 | ⌘0 |
| Previous / next passage | Ctrl+Alt+↑ / Ctrl+Alt+↓ | ⌥⌘↑ / ⌥⌘↓ |
| Select the previous / next passage too | Ctrl+Alt+Shift+↑ / ↓ | ⇧⌥⌘↑ / ↓ |
| Label the speaker, then go to the next passage | Ctrl+1 … Ctrl+9 | ⌘1 … ⌘9 |
| Split where you clicked (or at the playhead) | Ctrl+Alt+K | ⌥⌘K |
| Search | Ctrl+F | ⌘F |
| Show or hide the inspector | Ctrl+Alt+I | ⌥⌘I |
| Play or pause | Ctrl+P | ⌘P |
| Back / forward 5 seconds | Ctrl+Alt+← / Ctrl+Alt+→ | ⌥⌘← / ⌥⌘→ |
| Close the code picker | Esc | Esc |

In the code picker, ↑ and ↓ choose a code and Enter applies it. Merging, inserting and deleting passages are buttons in the inspector; they don't have shortcuts yet. Esc in the search field clears it. While you're typing in a field, Ctrl+Z undoes your typing in that field.

## Not yet

- Recording a meeting live, and telling speakers apart automatically.
- Using the graphics card for transcription. It runs on the processor, so a long interview takes a while with the larger models.
- AI summaries, code suggestions and key terms from the Mac app.

## Install

Download the installer for your system from [the website](https://jonathan-kab.github.io/hark/#download) or the [latest release](https://github.com/Jonathan-KAB/hark/releases/latest):

| System | File |
|---|---|
| Windows 10 or 11 | `Hark-Windows-x64-setup.exe` (or the `.msi`) |
| Ubuntu, Debian | `Hark-Linux-amd64.deb` |
| Fedora, openSUSE | `Hark-Linux-x86_64.rpm` |
| Any Linux | `Hark-Linux-x86_64.AppImage` (make it executable, then run it) |

On Linux, playback uses GStreamer. The .deb and .rpm recommend its plugins; if a recording won't play, install `gstreamer1.0-plugins-good` and `gstreamer1.0-libav` (Ubuntu, Debian) or `gstreamer1-plugins-good` and `gstreamer1-plugin-libav` (Fedora). The AppImage includes them.

The installers aren't code-signed yet. On Windows, SmartScreen may warn you: choose **More info → Run anyway**.

To update, install the new version over the old one; your projects aren't touched. Hark tells you when there's a new version (see *Updates* above).

## Build and test

You need Node 22+, Rust, CMake and Clang (whisper.cpp is compiled in). On Linux you also need the WebKitGTK development packages ([Tauri's list](https://v2.tauri.app/start/prerequisites/)).

```bash
cd desktop
npm install
npm run tauri dev       # run it
npm run tauri build     # make installers for this system
../scripts/test-desktop.sh          # all the tests (add --app on a Mac to smoke-test the packaged app)
```

The tests cover:
- the project logic (`tests/`), including a round trip through the Mac app's own loader when Swift is available
- the importers and transcription (`cargo test` in `src-tauri`; set `HARK_WHISPER_MODEL` to a `ggml-base.bin` to transcribe `tests/fixtures/speech.m4a` for real)
- the interface, driven in Chromium and WebKit (`tests-ui/`)

GitHub Actions builds and smoke-tests the Windows and Linux installers on every change, including transcribing a recording with Whisper. When a release is published, it attaches them to that release.

## How it's built

- **Tauri 2:** a small Rust backend (`src-tauri/`) reads and writes files, imports documents, and transcribes: [Symphonia](https://github.com/pdeljanov/Symphonia) decodes the audio and [whisper-rs](https://codeberg.org/tazz4843/whisper-rs) runs whisper.cpp. The interface uses the system's own web view: WebView2 on Windows, WebKitGTK on Linux.
- **Svelte 5** front end (`src/`). `src/lib/core.ts` holds the `.hark` format and every edit, with no UI code.
