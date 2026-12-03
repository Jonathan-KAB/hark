// Checks GitHub for a newer Hark once a day (or when asked) and offers the installer that
// fits this computer. Downloading opens the browser; the person runs the installer.
import * as os from "./platform";
import { LATEST_URL, installerFor, isNewer, versionOf, type InstallKind, type Release } from "./updates";

const AUTO = "checkForUpdatesAutomatically", LAST = "lastUpdateCheck", SKIPPED = "skippedUpdateVersion";
const DAY = 24 * 3600 * 1000;

export type UpdateState =
  | { kind: "available"; release: Release; current: string; install: InstallKind; userInitiated: boolean }
  | { kind: "current"; current: string }
  | { kind: "failed"; message: string };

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

  /** Once a day at most, quietly: says nothing unless there's an update. */
  async checkOnLaunch() {
    this.version = (await os.appInfo()).version;
    if (!os.inTauri && !(globalThis as any).__harkCheckUpdates) return; // keep UI tests offline
    const last = Number(localStorage.getItem(LAST) ?? 0);
    if (this.auto && Date.now() - last > DAY) await this.check(false);
  }

  async check(userInitiated: boolean) {
    if (this.busy) return;
    this.busy = true;
    try {
      const { version, install } = await os.appInfo();
      this.version = version;
      const res = await fetch(LATEST_URL, { headers: { Accept: "application/vnd.github+json" } });
      if (!res.ok) throw new Error("GitHub didn't answer. Try again later.");
      const release = (await res.json()) as Release;
      localStorage.setItem(LAST, String(Date.now()));
      const latest = versionOf(release);
      if (!isNewer(latest, version)) {
        if (userInitiated) this.shown = { kind: "current", current: version };
        return;
      }
      // Right after a release, the Windows and Linux installers take a few minutes to
      // appear. Wait for them rather than offering a download that isn't there.
      if (!userInitiated && (!installerFor(release, install) || localStorage.getItem(SKIPPED) === latest)) return;
      this.shown = { kind: "available", release, current: version, install, userInitiated };
    } catch (e) {
      if (userInitiated) this.shown = { kind: "failed", message: e instanceof Error ? e.message : String(e) };
    } finally {
      this.busy = false;
    }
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
