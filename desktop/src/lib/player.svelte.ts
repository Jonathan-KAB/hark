// Plays the current transcript's recording. The <audio> element lives in PlayerBar; this
// holds what the rest of the interface reads (time, playing) and the controls.
import * as core from "./core";
import * as os from "./platform";

class Player {
  docID = $state<string | null>(null);
  url = $state<string | null>(null);
  /** True when the document has a recording but it can't be found on this computer. */
  missing = $state(false);
  time = $state(0);
  duration = $state(0);
  playing = $state(false);
  rate = $state(1);
  #el: HTMLAudioElement | null = null;
  #frame = 0;
  #loading = 0;

  /** Points the player at a document's recording (or at nothing). */
  async load(doc: core.Doc | undefined, projectPath: string | null) {
    const id = doc?.kind === "transcript" ? doc.id : null;
    if (id === this.docID && (this.url || this.missing)) return;
    const ticket = ++this.#loading;
    this.pause();
    this.docID = id;
    this.url = null;
    this.missing = false;
    this.time = 0;
    this.duration = doc?.segments.at(-1)?.end ?? 0;
    if (!doc || !id) return;
    const candidates = core.mediaCandidates(doc, projectPath);
    if (!candidates.length) { this.missing = true; return; }
    const url = await os.mediaURL(candidates);
    if (ticket !== this.#loading) return;
    this.url = url;
    this.missing = !url;
  }

  attach(el: HTMLAudioElement | null) {
    this.#el = el;
    if (!el) return;
    el.playbackRate = this.rate;
    el.onloadedmetadata = () => { if (isFinite(el.duration)) this.duration = el.duration; };
    el.ontimeupdate = () => { this.time = el.currentTime; };
    el.onplay = () => { this.playing = true; this.#follow(); };
    el.onpause = el.onended = () => { this.playing = false; cancelAnimationFrame(this.#frame); this.time = el.currentTime; };
  }

  /** Smooth time while playing, for the word highlight. */
  #follow() {
    cancelAnimationFrame(this.#frame);
    const step = () => {
      if (!this.#el || this.#el.paused) return;
      this.time = this.#el.currentTime;
      this.#frame = requestAnimationFrame(step);
    };
    this.#frame = requestAnimationFrame(step);
  }

  get ready() { return !!this.url && !!this.#el; }

  async play(at?: number) {
    const el = this.#el;
    if (!el || !this.url) return;
    if (at != null) this.seek(at);
    try { await el.play(); } catch { /* interrupted by a pause or a new source */ }
  }

  pause() { this.#el?.pause(); }
  toggle() { if (this.playing) this.pause(); else void this.play(); }

  seek(t: number) {
    const el = this.#el;
    const max = this.duration || el?.duration || 0;
    const to = Math.max(0, max ? Math.min(t, max) : t);
    if (el) el.currentTime = to;
    this.time = to;
  }

  skip(seconds: number) { this.seek(this.time + seconds); }

  setRate(r: number) {
    this.rate = r;
    if (this.#el) this.#el.playbackRate = r;
  }
}

export const player = new Player();
(globalThis as any).__harkPlayer = player;
