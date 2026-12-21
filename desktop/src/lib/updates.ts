// Update checking, without any UI: which release is newer, which installer fits this
// computer, and release notes as blocks to render. Mirrors Updater.swift in the Mac app.

export const REPO = "Jonathan-KAB/hark";
export const LATEST_URL = `https://api.github.com/repos/${REPO}/releases/latest`;
export const RELEASES_URL = `https://api.github.com/repos/${REPO}/releases?per_page=30`;
export const RELEASES_PAGE = `https://github.com/${REPO}/releases`;

/** How Hark was installed on this computer (see app_info in src-tauri/src/lib.rs). */
export type InstallKind = "nsis" | "msi" | "appimage" | "deb" | "rpm" | "other";

export interface Release {
  tag_name: string;
  html_url: string;
  body?: string | null;
  assets: { name: string; browser_download_url: string }[];
  published_at?: string | null;
  draft?: boolean;
  prerelease?: boolean;
}

export const versionOf = (r: Release) => r.tag_name.replace(/^v/, "");

/** Compares dotted versions numerically: 0.10.0 is newer than 0.9.2. */
export function isNewer(a: string, b: string): boolean {
  const parts = (s: string) => s.split(".").map((p) => parseInt(p, 10) || 0);
  const x = parts(a), y = parts(b);
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    const l = x[i] ?? 0, r = y[i] ?? 0;
    if (l !== r) return l > r;
  }
  return false;
}

const ASSET: Record<Exclude<InstallKind, "other">, string> = {
  nsis: "Hark-Windows-x64-setup.exe",
  msi: "Hark-Windows-x64.msi",
  appimage: "Hark-Linux-x86_64.AppImage",
  deb: "Hark-Linux-amd64.deb",
  rpm: "Hark-Linux-x86_64.rpm",
};

/** The installer for this computer, or undefined if the release doesn't have it (yet). */
export function installerFor(r: Release, kind: InstallKind) {
  if (kind === "other") return undefined;
  return r.assets.find((a) => a.name === ASSET[kind]);
}

/** What to do with the download, in a sentence. */
export function howToInstall(kind: InstallKind): string {
  switch (kind) {
    case "nsis": case "msi": return "Run the installer when it's downloaded. It replaces this version and keeps your settings.";
    case "appimage": return "Replace your Hark AppImage with the downloaded one and make it executable.";
    case "deb": return "Open the downloaded .deb (or run sudo apt install ./Hark-Linux-amd64.deb) to upgrade.";
    case "rpm": return "Open the downloaded .rpm (or run sudo dnf upgrade ./Hark-Linux-x86_64.rpm) to upgrade.";
    default: return "Download the installer for your system from the release page.";
  }
}

/** Published releases newer than `after` (if given) and no newer than `upTo`, newest first. */
export function releasesBetween(all: Release[], after: string | null, upTo: string): Release[] {
  return all
    .filter((r) => !r.draft && !r.prerelease && !isNewer(versionOf(r), upTo) && (after === null || isNewer(versionOf(r), after)))
    .sort((a, b) => (isNewer(versionOf(a), versionOf(b)) ? -1 : isNewer(versionOf(b), versionOf(a)) ? 1 : 0));
}

export interface Span { text: string; bold?: boolean; code?: boolean; href?: string }
export interface NoteBlock { kind: "heading" | "item" | "text"; spans: Span[] }

/** A release's notes as headings, list items and paragraphs, with bold, code and links. */
export function noteBlocks(body?: string | null): NoteBlock[] {
  const blocks: { kind: NoteBlock["kind"]; text: string }[] = [];
  let paragraph = false; // whether the last block is a paragraph that can take more lines
  for (const raw of (body ?? "").split(/\r?\n/)) {
    const line = raw.trim();
    if (!line) { paragraph = false; continue; }
    if (line.startsWith("#")) { blocks.push({ kind: "heading", text: line.replace(/^#+/, "").trim() }); paragraph = false; }
    else if (line.startsWith("- ") || line.startsWith("* ")) { blocks.push({ kind: "item", text: line.slice(2) }); paragraph = false; }
    else if (paragraph) blocks[blocks.length - 1].text += " " + line;
    else { blocks.push({ kind: "text", text: line }); paragraph = true; }
  }
  return blocks.map((b) => ({ kind: b.kind, spans: inlineSpans(b.text) }));
}

/** **bold**, `code` and [links](https://…); anything else is plain text. */
export function inlineSpans(text: string): Span[] {
  const spans: Span[] = [];
  const re = /\*\*(.+?)\*\*|`([^`]+)`|\[([^\]]+)\]\((https?:\/\/[^)\s]+)\)/g;
  let at = 0;
  for (const m of text.matchAll(re)) {
    if (m.index > at) spans.push({ text: text.slice(at, m.index) });
    if (m[1] !== undefined) spans.push({ text: m[1], bold: true });
    else if (m[2] !== undefined) spans.push({ text: m[2], code: true });
    else spans.push({ text: m[3], href: m[4] });
    at = m.index + m[0].length;
  }
  if (at < text.length) spans.push({ text: text.slice(at) });
  return spans;
}
