// Everything that touches the operating system goes through here. Inside Tauri it calls
// the Rust commands and dialogs; in a plain browser (npm run dev, used for UI tests) it
// falls back to an in-memory stand-in so the interface can be exercised without Tauri.
import type { ImportedPassage } from "./core";

export const inTauri = typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;

async function tauri() {
  const [{ invoke }, dialog, { getCurrentWindow }] = await Promise.all([
    import("@tauri-apps/api/core"),
    import("@tauri-apps/plugin-dialog"),
    import("@tauri-apps/api/window"),
  ]);
  return { invoke, dialog, win: getCurrentWindow() };
}

export const IMPORTABLE = ["docx", "odt", "pdf", "txt", "text", "md", "markdown"];
/** Recordings Hark can transcribe (decoded in Rust by Symphonia). */
export const RECORDINGS = ["mp3", "m4a", "mp4", "m4v", "mov", "wav", "aac", "flac", "ogg", "oga", "mkv"];

/** In-browser stand-in: a small virtual disk that tests can fill. */
const memoryDisk = new Map<string, string>();
(globalThis as any).__harkDisk = memoryDisk;

export async function readText(path: string): Promise<string> {
  if (!inTauri) {
    const v = memoryDisk.get(path);
    if (v == null) throw new Error(`Couldn't open ${path}`);
    return v;
  }
  return (await tauri()).invoke<string>("read_text", { path });
}

export async function writeText(path: string, contents: string): Promise<void> {
  if (!inTauri) { memoryDisk.set(path, contents); return; }
  await (await tauri()).invoke("write_text", { path, contents });
}

/** Binary files written in the browser stand-in (Word reports), for tests to read. */
const memoryBytes = new Map<string, Uint8Array>();
(globalThis as any).__harkBytes = memoryBytes;

export async function writeBytes(path: string, contents: Uint8Array): Promise<void> {
  if (!inTauri) { memoryBytes.set(path, contents); return; }
  // Sent as a plain array: Tauri reads it as Vec<u8>.
  await (await tauri()).invoke("write_bytes", { path, contents: Array.from(contents) });
}

export async function importDocument(path: string): Promise<ImportedPassage[]> {
  if (!inTauri) {
    const text = memoryDisk.get(path) ?? "";
    return text.split(/\r?\n/).map((l) => l.trim()).filter(Boolean).map((line) => {
      const m = line.match(/^([A-Z][\p{L}0-9 .'’-]{0,30}?)\s*:\s+(.+)$/u);
      return m && m[1].split(" ").length <= 3
        ? { speaker: m[1].trim(), text: m[2], page: null }
        : { speaker: "", text: line, page: null };
    });
  }
  return (await tauri()).invoke<ImportedPassage[]>("import_document", { path });
}

/** Paths queued by tests for the next open/save dialog in the browser stand-in. */
const dialogAnswers: (string | string[] | null)[] = [];
(globalThis as any).__harkDialog = dialogAnswers;

export async function chooseFiles(): Promise<string[]> {
  if (!inTauri) return (dialogAnswers.shift() as string[]) ?? [];
  const r = await (await tauri()).dialog.open({
    multiple: true, title: "Import",
    filters: [{ name: "Documents and recordings", extensions: [...IMPORTABLE, ...RECORDINGS] }],
  });
  return r == null ? [] : Array.isArray(r) ? r : [r];
}

export async function chooseProject(): Promise<string | null> {
  if (!inTauri) return (dialogAnswers.shift() as string) ?? null;
  const r = await (await tauri()).dialog.open({ multiple: false, title: "Open Project", filters: [{ name: "Hark project", extensions: ["hark"] }] });
  return typeof r === "string" ? r : null;
}

export async function chooseSaveLocation(defaultName: string, ext: string, label: string): Promise<string | null> {
  if (!inTauri) return (dialogAnswers.shift() as string) ?? null;
  const r = await (await tauri()).dialog.save({ defaultPath: defaultName, filters: [{ name: label, extensions: [ext] }] });
  if (!r) return null;
  return r.toLowerCase().endsWith(`.${ext}`) ? r : `${r}.${ext}`;
}

/** Yes/no question. Returns true for the first (affirmative) choice. */
export async function ask(message: string, title: string, ok: string, cancel: string): Promise<boolean> {
  if (!inTauri) return (globalThis as any).__harkAsk ?? true;
  return (await tauri()).dialog.ask(message, { title, kind: "warning", okLabel: ok, cancelLabel: cancel });
}

export async function setTitle(title: string) {
  if (!inTauri) { document.title = title; return; }
  await (await tauri()).win.setTitle(title);
}

/** Files dropped onto the window (paths), and the close button. */
export async function listen(onDrop: (paths: string[]) => void, onClose: () => Promise<boolean>) {
  if (!inTauri) return;
  const { win } = await tauri();
  await win.onDragDropEvent((e) => { if (e.payload.type === "drop") onDrop(e.payload.paths); });
  await win.onCloseRequested(async (e) => { if (!(await onClose())) e.preventDefault(); });
}

export const isMac = typeof navigator !== "undefined" && /Mac/.test(navigator.platform);
export const mod = isMac ? "⌘" : "Ctrl+";
export const baseName = (path: string) => path.split(/[\\/]/).pop() ?? path;
export const stripExt = (name: string) => name.replace(/\.[^.]+$/, "");

/** The document named by HARK_SMOKE_TEST, when the app is run as an automated check. */
export async function smokeTestFile(): Promise<string | null> {
  if (!inTauri) return null;
  return (await tauri()).invoke<string | null>("smoke_test_file");
}

export async function smokeTestAudio(): Promise<[string, string] | null> {
  if (!inTauri) return null;
  return (await tauri()).invoke<[string, string] | null>("smoke_test_audio");
}

export async function smokeLog(message: string) {
  if (inTauri) await (await tauri()).invoke("smoke_log", { message });
  else console.log(message);
}

export async function quit(code: number) {
  if (inTauri) await (await tauri()).invoke("quit", { code });
}

/** The running version and how Hark was installed. In the browser stand-in, tests can set
 *  __harkAppInfo. */
export async function appInfo(): Promise<{ version: string; install: import("./updates").InstallKind }> {
  if (!inTauri) return (globalThis as any).__harkAppInfo ?? { version: "0.0.0", install: "other" };
  return (await tauri()).invoke("app_info");
}

/** Opens a web link in the default browser. */
export async function openURL(url: string) {
  if (!inTauri) { ((globalThis as any).__harkOpened ??= []).push(url); return; }
  const { openUrl } = await import("@tauri-apps/plugin-opener");
  await openUrl(url);
}

// ── Transcription and playback ────────────────────────────────────────────

export interface SpeechModel { id: string; label: string; detail: string; size: number; downloaded: boolean }

export type TranscribeEvent =
  | { kind: "stage"; stage: "reading" | "transcribing" }
  | { kind: "progress"; fraction: number }
  | { kind: "preview"; start: number; text: string }
  | { kind: "passage"; passage: { start: number; end: number; text: string; words: { w: string; s: number; e: number }[] } };

/** In-browser stand-in for tests: models, and a transcript per recording path. */
const fake = (globalThis as any).__harkSpeech ??= {
  models: [
    { id: "base", label: "Quick", detail: "Fastest.", size: 147951465, downloaded: false },
    { id: "small", label: "Balanced", detail: "Recommended.", size: 487601967, downloaded: false },
  ] as SpeechModel[],
  transcripts: {} as Record<string, TranscribeEvent[]>,
  cancelled: false,
};

async function channel<T>(onMessage: (m: T) => void) {
  const { Channel } = await import("@tauri-apps/api/core");
  const ch = new Channel<T>();
  ch.onmessage = onMessage;
  return ch;
}

export async function speechModels(): Promise<SpeechModel[]> {
  if (!inTauri) return fake.models.map((m: SpeechModel) => ({ ...m }));
  return (await tauri()).invoke<SpeechModel[]>("speech_models");
}

export async function downloadModel(id: string, onProgress: (fraction: number) => void): Promise<void> {
  if (!inTauri) {
    fake.cancelled = false;
    for (const f of [0.25, 0.5, 0.75, 1]) {
      await new Promise((r) => setTimeout(r, 30));
      if (fake.cancelled) throw new Error("Cancelled.");
      onProgress(f);
    }
    fake.models.find((m: SpeechModel) => m.id === id).downloaded = true;
    return;
  }
  await (await tauri()).invoke("download_model", { id, onProgress: await channel(onProgress) });
}

/** Transcribes a recording; resolves with the language heard. */
export async function transcribeMedia(path: string, model: string, language: string, onEvent: (e: TranscribeEvent) => void): Promise<string> {
  if (!inTauri) {
    fake.cancelled = false;
    const events: TranscribeEvent[] | undefined = fake.transcripts[path];
    if (!events) throw new Error(`Hark can't read the audio in ${baseName(path)}.`);
    onEvent({ kind: "stage", stage: "transcribing" });
    for (const e of events) {
      await new Promise((r) => setTimeout(r, 40));
      if (fake.cancelled) break;
      onEvent(e);
    }
    return "en";
  }
  return (await tauri()).invoke<string>("transcribe_media", { path, model, language, onEvent: await channel(onEvent) });
}

export async function cancelWork() {
  if (!inTauri) { fake.cancelled = true; return; }
  await (await tauri()).invoke("cancel_work");
}

/** A URL the page can play, for the first candidate path that exists; null if none does. */
export async function mediaURL(candidates: string[]): Promise<string | null> {
  if (!inTauri) {
    const found = candidates.find((c) => (globalThis as any).__harkMedia?.[c]);
    return found ? (globalThis as any).__harkMedia[found] : null;
  }
  const t = await tauri();
  const path = await t.invoke<string | null>("allow_media", { candidates });
  if (!path) return null;
  const { convertFileSrc } = await import("@tauri-apps/api/core");
  return convertFileSrc(path);
}

export const dirName = (path: string) => path.replace(/[\\/][^\\/]*$/, "");
export const sep = (path: string) => (path.includes("\\") && !path.includes("/") ? "\\" : "/");

// ── Similar passages ──────────────────────────────────────────────────────

export interface SentenceModel { id: string; label: string; detail: string; size: number; downloaded: boolean }
export interface Ranked { id: string; distance: number }

/** In-browser stand-in for tests: the models, and similarity by shared words instead of meaning. */
const fakeSimilar = (globalThis as any).__harkSimilar ??= {
  models: [
    { id: "english", label: "English", detail: "Small and quick.", size: 91335235, downloaded: false },
    { id: "multilingual", label: "Many languages", detail: "Over 50 languages.", size: 479723763, downloaded: false },
  ] as SentenceModel[],
  cancelled: false,
};

export async function similarModels(): Promise<SentenceModel[]> {
  if (!inTauri) return fakeSimilar.models.map((m: SentenceModel) => ({ ...m }));
  return (await tauri()).invoke<SentenceModel[]>("similar_models");
}

export async function downloadSimilarModel(id: string, onProgress: (fraction: number) => void): Promise<void> {
  if (!inTauri) {
    fakeSimilar.cancelled = false;
    for (const f of [0.25, 0.5, 0.75, 1]) {
      await new Promise((r) => setTimeout(r, 30));
      if (fakeSimilar.cancelled) throw new Error("Cancelled.");
      onProgress(f);
    }
    fakeSimilar.models.find((m: SentenceModel) => m.id === id).downloaded = true;
    return;
  }
  await (await tauri()).invoke("download_similar_model", { id, onProgress: await channel(onProgress) });
}

export async function cancelSimilarDownload() {
  if (!inTauri) { fakeSimilar.cancelled = true; return; }
  await (await tauri()).invoke("cancel_similar_download");
}

/** Candidate passages ranked by closeness in meaning to any example, closest first. */
export async function similarPassages(model: string, examples: string[], candidates: { id: string; text: string }[],
                                      limit: number, onProgress: (fraction: number) => void): Promise<Ranked[]> {
  if (!inTauri) {
    const words = (t: string) => new Set(t.toLowerCase().match(/[\p{L}\p{N}']+/gu) ?? []);
    const ex = examples.map(words);
    onProgress(1);
    return candidates
      .filter((c) => c.text.split(" ").filter(Boolean).length >= 4)
      .map((c) => {
        const w = words(c.text);
        const best = Math.max(0, ...ex.map((e) => [...w].filter((x) => e.has(x)).length / Math.max(1, new Set([...w, ...e]).size)));
        return { id: c.id, distance: 1 - best };
      })
      .sort((a, b) => a.distance - b.distance)
      .slice(0, limit);
  }
  return (await tauri()).invoke<Ranked[]>("similar_passages", { model, examples, candidates, limit, onProgress: await channel(onProgress) });
}
