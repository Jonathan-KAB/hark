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
    filters: [{ name: "Documents", extensions: IMPORTABLE }],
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
