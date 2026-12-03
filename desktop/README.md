# Hark for Windows and Linux

A preview of Hark for Windows and Linux. It opens and saves the same `.hark` projects as Hark for Mac, so a project can move between computers, and between people on different systems.

## What it does today

- **Import** Word (.docx), OpenDocument (.odt), PDF and text files. Each paragraph becomes a passage, and lines like `Interviewer: …` become speakers. The rules are the same as on the Mac, so a file splits the same way on every system.
- **Code:** highlight words, press **Ctrl+K**, type a code and press **Enter**. Recent codes appear as one-click buttons next to the highlighted words.
- **Group codes into themes:** each code and group has its own page with a definition or description, and every quotation, with *Show in Context*.
- **Overview:** your codebook and a code-by-document table, with a subtotal for each group.
- **Edit passages:** change the text (codes stay on their words), and split, merge, insert and delete passages. **Ctrl+Z** undoes any change.
- **Export** quotations and the codebook as CSV.
- **Light and dark:** follows your system, or choose one in the ☰ menu.
- **Updates:** once a day Hark checks for a new version. If there is one, it shows what's new and downloads the right installer for how you installed it (setup.exe, .msi, .deb, .rpm or AppImage). Choose **☰ → Check for Updates…** to check now, or turn off **Check Automatically** in the same menu.

## Keyboard shortcuts

| | Windows and Linux | Mac (when built here) |
|---|---|---|
| Code the selected words (or the whole passage) | Ctrl+K | ⌘K |
| Import documents | Ctrl+I | ⌘I |
| New / open / save project | Ctrl+N / Ctrl+O / Ctrl+S | ⌘N / ⌘O / ⌘S |
| Save as | Ctrl+Shift+S | ⇧⌘S |
| Undo / redo | Ctrl+Z / Ctrl+Shift+Z (or Ctrl+Y) | ⌘Z / ⇧⌘Z |
| Overview | Ctrl+0 | ⌘0 |
| Previous / next passage | Ctrl+Alt+↑ / Ctrl+Alt+↓ | ⌥⌘↑ / ⌥⌘↓ |
| Show or hide the inspector | Ctrl+Alt+I | ⌥⌘I |
| Close the code picker | Esc | Esc |

In the code picker, ↑ and ↓ choose a code and Enter applies it. Splitting, merging, inserting and deleting passages are buttons in the inspector; they don't have shortcuts yet. While you're typing in a field, Ctrl+Z undoes your typing in that field.

## Not yet

- Transcribing audio and video, and playback. Transcripts made on a Mac open as text that you can code. Local transcription with whisper.cpp is the next milestone.
- The Word report, AI summaries and similar-passage search from the Mac app.

## Install

Download the installer for your system from the [latest release](https://github.com/Jonathan-KAB/hark/releases/latest):

| System | File |
|---|---|
| Windows 10 or 11 | `Hark-Windows-x64-setup.exe` (or the `.msi`) |
| Ubuntu, Debian | `Hark-Linux-amd64.deb` |
| Fedora, openSUSE | `Hark-Linux-x86_64.rpm` |
| Any Linux | `Hark-Linux-x86_64.AppImage` (make it executable, then run it) |

The installers aren't code-signed yet. On Windows, SmartScreen may warn you: choose **More info → Run anyway**.

To update, install the new version over the old one; your projects aren't touched. Hark tells you when there's a new version (see *Updates* above).

## Build and test

You need Node 22+ and Rust. On Linux you also need the WebKitGTK development packages ([Tauri's list](https://v2.tauri.app/start/prerequisites/)).

```bash
cd desktop
npm install
npm run tauri dev       # run it
npm run tauri build     # make installers for this system
../scripts/test-desktop.sh          # all the tests (add --app on a Mac to smoke-test the packaged app)
```

The tests cover:
- the project logic (`tests/`), including a round trip through the Mac app's own loader when Swift is available
- the importers (`cargo test` in `src-tauri`)
- the interface, driven in Chromium and WebKit (`tests-ui/`)

GitHub Actions builds and smoke-tests the Windows and Linux installers on every change. When a release is published, it attaches them to that release.

## How it's built

- **Tauri 2:** a small Rust backend (`src-tauri/`) reads and writes files and imports documents. The interface uses the system's own web view: WebView2 on Windows, WebKitGTK on Linux.
- **Svelte 5** front end (`src/`). `src/lib/core.ts` holds the `.hark` format and every edit, with no UI code.
