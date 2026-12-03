// Transcribes recordings one after another, on this computer. The first time, it asks which
// speech model to use and downloads it. Results go into the document as one undoable step.
import { app } from "./app.svelte";
import * as core from "./core";
import * as os from "./platform";

export interface Job { docID: string; path: string }

export interface Current {
  docID: string;
  stage: "model" | "reading" | "transcribing";
  fraction: number;
  /** Lines heard so far, shown while the word timings are worked out. */
  preview: string[];
}

/** Languages Whisper handles well, plus "auto". Codes are Whisper's. */
export const LANGUAGES: [string, string][] = [
  ["auto", "Detect automatically"], ["en", "English"], ["es", "Spanish"], ["fr", "French"], ["de", "German"],
  ["it", "Italian"], ["pt", "Portuguese"], ["nl", "Dutch"], ["sv", "Swedish"], ["da", "Danish"], ["no", "Norwegian"],
  ["fi", "Finnish"], ["pl", "Polish"], ["cs", "Czech"], ["ru", "Russian"], ["uk", "Ukrainian"], ["tr", "Turkish"],
  ["el", "Greek"], ["ar", "Arabic"], ["he", "Hebrew"], ["fa", "Persian"], ["hi", "Hindi"], ["ur", "Urdu"],
  ["bn", "Bengali"], ["zh", "Chinese"], ["ja", "Japanese"], ["ko", "Korean"], ["id", "Indonesian"], ["ms", "Malay"],
  ["vi", "Vietnamese"], ["th", "Thai"], ["tl", "Tagalog"], ["sw", "Swahili"], ["af", "Afrikaans"], ["yo", "Yoruba"],
  ["ha", "Hausa"], ["am", "Amharic"],
];

const MODEL_KEY = "speechModel", LANGUAGE_KEY = "speechLanguage";

class Transcriber {
  queue = $state<Job[]>([]);
  current = $state<Current | null>(null);
  model = $state("small");
  language = $state("auto");
  models = $state<os.SpeechModel[]>([]);
  /** The speech model window: "first" before the first transcription, "settings" from the menu. */
  dialog = $state<"first" | "settings" | null>(null);
  download = $state<{ id: string; fraction: number } | null>(null);

  #stopping = false;
  #modelChosen: ((ok: boolean) => void) | null = null;

  constructor() {
    if (typeof localStorage !== "undefined") {
      this.model = localStorage.getItem(MODEL_KEY) ?? "small";
      this.language = localStorage.getItem(LANGUAGE_KEY) ?? "auto";
    }
  }

  setModel(id: string) { this.model = id; localStorage.setItem(MODEL_KEY, id); }
  setLanguage(code: string) { this.language = code; localStorage.setItem(LANGUAGE_KEY, code); }

  /** "Transcribing 34%", "Waiting", or "" for a document. */
  statusOf(docID: string): string {
    const c = this.current;
    if (c?.docID === docID) {
      if (c.stage === "model") return "Needs a speech model";
      if (c.stage === "reading") return "Reading the recording…";
      return `Transcribing ${Math.round(c.fraction * 100)}%`;
    }
    return this.queue.some((j) => j.docID === docID) ? "Waiting to transcribe" : "";
  }

  isBusyWith(docID: string) { return this.current?.docID === docID || this.queue.some((j) => j.docID === docID); }

  enqueue(job: Job) {
    if (this.isBusyWith(job.docID)) return;
    this.queue.push(job);
    void this.#run();
  }

  /** Stops one document's transcription (keeping what's done) or takes it out of the queue. */
  async stop(docID: string) {
    if (this.current?.docID === docID) {
      this.#stopping = true;
      this.#modelChosen?.(false);
      await os.cancelWork();
    } else {
      this.queue = this.queue.filter((j) => j.docID !== docID);
    }
  }

  /** When the project is closed. */
  async stopAll() {
    this.queue = [];
    if (this.current) await this.stop(this.current.docID);
  }

  async refreshModels() {
    try { this.models = await os.speechModels(); } catch { this.models = []; }
  }

  // ── Model window ──────────────────────────────────────────────────────

  async openSettings() {
    await this.refreshModels();
    this.dialog = "settings";
  }

  /** Downloads the chosen model if needed. From the first-run window this then starts transcribing. */
  async downloadAndContinue() {
    const id = this.model;
    if (!this.models.find((m) => m.id === id)?.downloaded) {
      this.download = { id, fraction: 0 };
      try {
        await os.downloadModel(id, (fraction) => { if (this.download) this.download.fraction = fraction; });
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
    if (this.download) await os.cancelWork();
    this.download = null;
    const first = this.dialog === "first";
    this.dialog = null;
    if (first) this.#modelChosen?.(false);
  }

  // ── Running ───────────────────────────────────────────────────────────

  async #run() {
    if (this.current) return;
    while (this.queue.length) {
      const job = this.queue.shift()!;
      if (!core.findDoc(app.project, job.docID)) continue;
      await this.#transcribe(job);
    }
  }

  async #ensureModel(): Promise<boolean> {
    await this.refreshModels();
    if (this.models.find((m) => m.id === this.model)?.downloaded) return true;
    if (!this.models.length) return false;
    this.dialog = "first";
    return new Promise((resolve) => (this.#modelChosen = (ok) => { this.#modelChosen = null; resolve(ok); }));
  }

  async #transcribe(job: Job) {
    this.#stopping = false;
    this.current = { docID: job.docID, stage: "model", fraction: 0, preview: [] };
    try {
      if (!(await this.#ensureModel())) {
        // Without a model nothing else in the queue can run either.
        this.queue = [];
        if (!this.#stopping) app.say("Transcription needs a speech model. Choose Transcribe in the document when you're ready.");
        return;
      }
      const cur = this.current!;
      cur.stage = "reading";
      const passages: core.TranscribedPassage[] = [];
      let error: string | null = null;
      try {
        await os.transcribeMedia(job.path, this.model, this.language, (e) => {
          if (e.kind === "stage") cur.stage = e.stage;
          else if (e.kind === "progress") cur.fraction = e.fraction;
          else if (e.kind === "preview") cur.preview.push(e.text);
          else passages.push(e.passage);
        });
      } catch (e) {
        error = message(e);
      }
      const doc = core.findDoc(app.project, job.docID);
      if (!doc) return; // deleted, or another project was opened
      if (passages.length) {
        app.checkpoint();
        core.setTranscript(app.project, job.docID, passages);
        if (app.selectedSegID && !core.findSegment(app.project, app.selectedSegID)) app.selectedSegID = null;
      }
      if (error && !(this.#stopping && error === "Cancelled.")) app.fail(`Couldn't transcribe ${doc.name}: ${error}`);
      else if (this.#stopping) app.say(passages.length ? `Stopped. Kept the first ${passages.length} passages of ${doc.name}.` : `Stopped transcribing ${doc.name}.`);
      else if (!passages.length) app.fail(`No speech was found in ${doc.name}.`);
      else app.say(`Transcribed ${doc.name}.`);
    } finally {
      this.current = null;
    }
  }
}

const message = (e: unknown) => (e instanceof Error ? e.message : String(e));

export const transcriber = new Transcriber();
(globalThis as any).__harkTranscriber = transcriber;
