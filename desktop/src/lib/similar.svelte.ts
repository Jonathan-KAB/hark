// Similar passages: for a code, passages across the project that read like its quotations
// but aren't coded with it, found by meaning with a sentence model run on this computer.
// The first time, it asks which model to use (English, or many languages) and downloads it.
import { app } from "./app.svelte";
import * as core from "./core";
import * as os from "./platform";
import { transcriber } from "./transcriber.svelte";

export interface Result { docID: string; segID: string; distance: number }

const MODEL_KEY = "similarModel";
const LIMIT = 12;

class Similar {
  models = $state<os.SentenceModel[]>([]);
  model = $state("english");
  /** The model window: "first" before the first search, "settings" from the menu. */
  dialog = $state<"first" | "settings" | null>(null);
  download = $state<{ id: string; fraction: number } | null>(null);
  /** The code being searched for, and how far through the passages it is. */
  running = $state<{ codeID: string; fraction: number } | null>(null);
  results = $state<Record<string, Result[]>>({});

  #modelChosen: ((ok: boolean) => void) | null = null;


  setModel(id: string) { this.model = id; localStorage.setItem(MODEL_KEY, id); }

  /** A new project was opened: results belong to the old one. */
  reset() { this.results = {}; }

  async refreshModels() {
    // Until one is chosen, suggest the one that fits the language recordings are transcribed in.
    // (Read here, not when this module loads: it and the transcriber import each other.)
    const saved = typeof localStorage !== "undefined" ? localStorage.getItem(MODEL_KEY) : null;
    this.model = saved ?? (["auto", "en"].includes(transcriber.language) ? "english" : "multilingual");
    try { this.models = await os.similarModels(); } catch { this.models = []; }
  }

  async openSettings() {
    await this.refreshModels();
    this.dialog = "settings";
  }

  /** Downloads the chosen model if needed. From the first-use window this then runs the search. */
  async downloadAndContinue() {
    const id = this.model;
    localStorage.setItem(MODEL_KEY, id);
    if (!this.models.find((m) => m.id === id)?.downloaded) {
      this.download = { id, fraction: 0 };
      try {
        await os.downloadSimilarModel(id, (fraction) => { if (this.download) this.download.fraction = fraction; });
      } catch (e) {
        this.download = null;
        if (message(e) !== "Cancelled.") app.fail(message(e));
        return;
      }
      this.download = null;
      await this.refreshModels();
    }
    const first = this.dialog === "first";
    this.dialog = null;
    if (first) this.#modelChosen?.(true);
  }

  async closeDialog() {
    if (this.download) await os.cancelSimilarDownload();
    this.download = null;
    const first = this.dialog === "first";
    this.dialog = null;
    if (first) this.#modelChosen?.(false);
  }

  async #ensureModel(): Promise<boolean> {
    await this.refreshModels();
    if (this.models.find((m) => m.id === this.model)?.downloaded) return true;
    if (!this.models.length) return false;
    this.dialog = "first";
    return new Promise((resolve) => (this.#modelChosen = (ok) => { this.#modelChosen = null; resolve(ok); }));
  }

  /** Finds passages like this code's quotations that aren't coded with it. */
  async find(codeID: string) {
    if (this.running) return;
    const p = app.project;
    const quotes = core.quotationsWith(p, codeID);
    if (!quotes.length) { app.say("Code at least one quotation first, then Hark can find passages like it."); return; }
    this.running = { codeID, fraction: 0 };
    try {
      if (!(await this.#ensureModel())) return;
      const coded = new Set(quotes.map((q) => q.segmentID));
      const where = new Map<string, string>();
      const candidates: { id: string; text: string }[] = [];
      for (const d of p.documents) {
        for (const s of d.segments) {
          if (coded.has(s.id)) continue;
          candidates.push({ id: s.id, text: s.text });
          where.set(s.id, d.id);
        }
      }
      const ranked = await os.similarPassages(this.model, quotes.map((q) => q.text), candidates, LIMIT,
        (f) => { if (this.running) this.running.fraction = f; });
      this.results[codeID] = ranked.map((r) => ({ docID: where.get(r.id)!, segID: r.id, distance: r.distance }));
    } catch (e) {
      app.fail(message(e));
    } finally {
      this.running = null;
    }
  }

  /** Takes a passage off the list (once it's been coded). */
  drop(codeID: string, segID: string) {
    this.results[codeID] = (this.results[codeID] ?? []).filter((r) => r.segID !== segID);
  }
}

const message = (e: unknown) => (e instanceof Error ? e.message : String(e));

export const similar = new Similar();
(globalThis as any).__harkSimilarState = similar;
