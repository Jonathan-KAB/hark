// Update checking, without any UI: which release is newer, which installer fits this
// computer, and release notes as plain text. Mirrors Updater.swift in the Mac app.

export const REPO = "Jonathan-KAB/hark";
export const LATEST_URL = `https://api.github.com/repos/${REPO}/releases/latest`;

/** How Hark was installed on this computer (see app_info in src-tauri/src/lib.rs). */
export type InstallKind = "nsis" | "msi" | "appimage" | "deb" | "rpm" | "other";

export interface Release {
  tag_name: string;
  html_url: string;
  body?: string | null;
  assets: { name: string; browser_download_url: string }[];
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

/** Release notes without Markdown markup, kept short enough for a dialog. */
export function plainNotes(body?: string | null): string {
  if (!body) return "";
  let text = body.split("\n").map((raw) => {
    let line = raw.trim();
    if (line.startsWith("#")) line = line.replace(/^#+/, "").trim();
    if (line.startsWith("- ") || line.startsWith("* ")) line = "• " + line.slice(2);
    return line.replaceAll("**", "").replaceAll("`", "");
  }).join("\n").trim();
  text = text.replace(/\n{3,}/g, "\n\n");
  return text.length > 900 ? text.slice(0, 900) + "…" : text;
}
