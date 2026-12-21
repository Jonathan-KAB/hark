// Checks GitHub for a newer Hark once a day (or when asked) and offers the installer that
// fits this computer. Downloading opens the browser; the person runs the installer.
// The first time a new version runs, it shows what changed since the last one.
import * as os from "./platform";
import { LATEST_URL, RELEASES_PAGE, RELEASES_URL, installerFor, isNewer, releasesBetween, versionOf, type InstallKind, type Release } from "./updates";

const AUTO = "checkForUpdatesAutomatically", LAST = "lastUpdateCheck", SKIPPED = "skippedUpdateVersion", LAST_RUN = "lastRunVersion";
const DAY = 24 * 3600 * 1000;

export type UpdateState =
  | { kind: "available"; release: Release; notes: Release[]; current: string; install: InstallKind; userInitiated: boolean }
  | { kind: "notes"; heading: string; releases: Release[] }
  | { kind: "current"; current: string }
  | { kind: "failed"; title: string; message: string };

async function getJSON<T>(url: string): Promise<T> {
  const res = await fetch(url, { headers: { Accept: "application/vnd.github+json" } });
  if (!res.ok) throw new Error("GitHub didn't answer. Try again later.");
  return (await res.json()) as T;
}

class Updater {
  auto = $state(true);
  busy = $state(false);
  version = $state("");
  /** What the update dialog shows; null when it's closed. */
  shown = $state<UpdateState | null>(null);

  constructor() {
    if (typeof localStorage !== "undefined") this.auto = localStorage.getItem(AUTO) !== "false";
  }

  setAuto(on: boolean) {
    this.auto = on;
    localStorage.setItem(AUTO, String(on));
  }

  /** The first time a new version runs, shows what changed. Otherwise, once a day at most,
   *  checks quietly: says nothing unless there's an update. */
  async checkOnLaunch() {
    this.version = (await os.appInfo()).version;
    if (!os.inTauri && !(globalThis as any).__harkCheckUpdates) return; // keep UI tests offline
    if (this.whatsNewAfterUpdate()) return;
    const last = Number(localStorage.getItem(LAST) ?? 0);
    if (this.auto && Date.now() - last > DAY) await this.check(false);
  }

  async check(userInitiated: boolean) {
    if (this.busy) return;
    this.busy = true;
    try {
      const { version, install } = await os.appInfo();
      this.version = version;
      const release = await getJSON<Release>(LATEST_URL);
      localStorage.setItem(LAST, String(Date.now()));
      const latest = versionOf(release);
      if (!isNewer(latest, version)) {
        if (userInitiated) this.shown = { kind: "current", current: version };
        return;
      }
      // Right after a release, the Windows and Linux installers take a few minutes to
      // appear. Wait for them rather than offering a download that isn't there.
      if (!userInitiated && (!installerFor(release, install) || localStorage.getItem(SKIPPED) === latest)) return;
      // Every release since the running one, so nothing skipped goes unmentioned.
      let notes: Release[] = [];
      try { notes = releasesBetween(await getJSON<Release[]>(RELEASES_URL), version, latest); } catch { /* the latest's notes will do */ }
      this.shown = { kind: "available", release, notes: notes.length ? notes : [release], current: version, install, userInitiated };
    } catch (e) {
      if (userInitiated) this.shown = { kind: "failed", title: "Couldn't check for updates", message: e instanceof Error ? e.message : String(e) };
    } finally {
      this.busy = false;
    }
  }

  /** ☰ → What's New: the notes of recent releases, up to the one running. */
  async showReleaseNotes() {
    if (this.busy) return;
    this.busy = true;
    try {
      this.version = (await os.appInfo()).version;
      const releases = releasesBetween(await getJSON<Release[]>(RELEASES_URL), null, this.version).slice(0, 10);
      if (releases.length) this.shown = { kind: "notes", heading: "What's New in Hark", releases };
      else await os.openURL(RELEASES_PAGE);
    } catch (e) {
      this.shown = { kind: "failed", title: "Couldn't get the release notes", message: e instanceof Error ? e.message : String(e) };
    } finally {
      this.busy = false;
    }
  }

  /** Records the version that's running. If it's newer than the one that ran last, shows the
   *  notes of every release in between and returns true. */
  private whatsNewAfterUpdate(): boolean {
    const previous = localStorage.getItem(LAST_RUN);
    localStorage.setItem(LAST_RUN, this.version);
    if (previous !== null) {
      if (!isNewer(this.version, previous)) return false;
    } else if (localStorage.getItem(LAST) === null) {
      return false; // a new install, not an update
    }
    // Versions before this one didn't record themselves; then show just this version's notes.
    void this.showWhatsNew(previous);
    return true;
  }

  private async showWhatsNew(previous: string | null) {
    try {
      const all = await getJSON<Release[]>(RELEASES_URL);
      const releases = previous !== null ? releasesBetween(all, previous, this.version) : all.filter((r) => versionOf(r) === this.version);
      if (releases.length && !this.shown) this.shown = { kind: "notes", heading: `Hark has been updated to ${this.version}`, releases };
    } catch { /* offline: say nothing */ }
  }

  async download() {
    const s = this.shown;
    if (s?.kind !== "available") return;
    await os.openURL(installerFor(s.release, s.install)?.browser_download_url ?? s.release.html_url);
    this.shown = null;
  }

  skip() {
    const s = this.shown;
    if (s?.kind === "available") localStorage.setItem(SKIPPED, versionOf(s.release));
    this.shown = null;
  }
}

export const updater = new Updater();
(globalThis as any).__harkUpdater = updater;
