// The app's state: the open project, what's selected, undo, saving. Components read from
// `app` and call its methods; the project edits themselves live in core.ts.
import * as core from "./core";
import type { Code, ProjectFile, Quotation } from "./core";
import * as os from "./platform";
import { transcriber } from "./transcriber.svelte";
import { player } from "./player.svelte";
import { reportDocx } from "./docx";
import { similar } from "./similar.svelte";

export type Page =
  | { kind: "overview" }
  | { kind: "document"; id: string }
  | { kind: "code"; id: string }
  | { kind: "group"; id: string };

/** What the code picker will code. */
export type PickerTarget =
  | { kind: "selection"; segID: string; location: number; length: number }
  | { kind: "passage"; segID: string }
  | { kind: "quotation"; id: string }
  | { kind: "search"; term: string };

export type Appearance = "system" | "light" | "dark";

const UNDO_LIMIT = 100;

class App {
  project = $state<ProjectFile>(core.emptyProject());
  path = $state<string | null>(null);
  dirty = $state(false);
  page = $state<Page>({ kind: "overview" });
  selectedSegID = $state<string | null>(null);
  /** With Shift-click: the other end of a run of selected passages (for labelling speakers). */
  rangeEndID = $state<string | null>(null);
  /** Where the last click in a passage's text landed, for Split Here. */
  caret = $state<{ segID: string; offset: number } | null>(null);
  selectedQuoteID = $state<string | null>(null);
  /** The words highlighted in a passage, as a UTF-16 range. */
  selection = $state<{ segID: string; location: number; length: number } | null>(null);
  picker = $state<PickerTarget | null>(null);
  pickerGroupID = $state<string | null>(null);
  showInspector = $state(true);
  collapsed = $state<Record<string, boolean>>({});
  recentCodeIDs = $state<string[]>([]);
  notice = $state<{ text: string; error?: boolean } | null>(null);
  busy = $state(false);
  appearance = $state<Appearance>("system");
  /** The search field: filters the open document's passages; "Code All Matches" codes every sentence. */
  searchText = $state("");
  /** Set to scroll a passage into view; DocumentView clears it. */
  reveal = $state<string | null>(null);

  #undo: string[] = [];
  #redo: string[] = [];
  #typingKey: string | null = null;

  constructor() {
    if (typeof localStorage !== "undefined") {
      this.appearance = (localStorage.getItem("appearance") as Appearance) ?? "system";
    }
  }

  // ── Derived ─────────────────────────────────────────────────────────────

  get title() {
    return this.path ? os.stripExt(os.baseName(this.path)) : "Untitled Project";
  }

  get currentDoc() {
    return this.page.kind === "document" ? core.findDoc(this.project, (this.page as { id: string }).id) : undefined;
  }

  get selectedSegment() {
    return this.selectedSegID ? core.findSegment(this.project, this.selectedSegID) : undefined;
  }

  /** The open document's passages that match the search (all of them with no search). */
  get visibleSegments(): core.Segment[] {
    const doc = this.currentDoc;
    if (!doc) return [];
    return this.searchText.trim() ? doc.segments.filter((s) => core.passageMatches(s, this.searchText)) : doc.segments;
  }

  /** The selected passages in document order: one, or a run made with Shift-click (of the passages shown). */
  get selectedSegIDs(): string[] {
    const list = this.visibleSegments, first = this.selectedSegID;
    if (!first) return [];
    const a = list.findIndex((s) => s.id === first);
    const b = this.rangeEndID ? list.findIndex((s) => s.id === this.rangeEndID) : -1;
    if (a < 0 || b < 0) return [first];
    return list.slice(Math.min(a, b), Math.max(a, b) + 1).map((s) => s.id);
  }

  /** The passage being heard, while the open document's recording plays or is paused part-way. */
  get playingSegment() {
    const doc = this.currentDoc;
    if (!doc || player.docID !== doc.id || !player.url || !(player.playing || player.time > 0)) return undefined;
    return core.segmentAt(doc, player.time);
  }

  get recentCodes(): Code[] {
    return this.recentCodeIDs.map((id) => core.findCode(this.project, id)).filter((c): c is Code => !!c).slice(0, 6);
  }

  // ── Undo ────────────────────────────────────────────────────────────────

  /** Call before every change, so ⌘Z can put it back. */
  checkpoint() {
    this.#typingKey = null;
    this.#push();
  }

  /** For typing in a field: one undo step per field, not per keystroke. */
  typingCheckpoint(key: string) {
    if (this.#typingKey === key) return;
    this.#typingKey = key;
    this.#push();
  }

  #push() {
    this.#undo.push(JSON.stringify(this.project));
    if (this.#undo.length > UNDO_LIMIT) this.#undo.shift();
    this.#redo = [];
    this.dirty = true;
  }

  get canUndo() { return this.#undo.length > 0; }

  undo() { this.#swap(this.#undo, this.#redo); }
  redo() { this.#swap(this.#redo, this.#undo); }

  #swap(from: string[], to: string[]) {
    const prev = from.pop();
    if (!prev) return;
    to.push(JSON.stringify(this.project));
    this.project = JSON.parse(prev);
    this.#typingKey = null;
    this.dirty = true;
    this.#validateSelection();
  }

  #validateSelection() {
    const p = this.project;
    if (this.selectedSegID && !core.findSegment(p, this.selectedSegID)) this.selectedSegID = null;
    if (!this.selectedSegID || (this.rangeEndID && !core.findSegment(p, this.rangeEndID))) this.rangeEndID = null;
    if (this.selectedQuoteID && !p.quotations.some((q) => q.id === this.selectedQuoteID)) this.selectedQuoteID = null;
    const pg = this.page;
    const exists = pg.kind === "overview" || (pg.kind === "document" ? core.findDoc(p, pg.id)
      : pg.kind === "code" ? core.findCode(p, pg.id) : core.findGroup(p, pg.id));
    if (!exists) this.page = { kind: "overview" };
  }

  // ── Projects ────────────────────────────────────────────────────────────

  async confirmDiscard(): Promise<boolean> {
    if (!this.dirty || !this.project.documents.length) return true;
    if (this.path) return this.save();
    const save = await os.ask("Your documents, codes and edits haven't been saved yet.", "Save this project first?", "Save…", "Don't Save");
    return save ? this.save() : true;
  }

  async newProject() {
    if (!(await this.confirmDiscard())) return;
    this.#load(core.emptyProject(), null);
  }

  async openProject(path?: string) {
    if (!(await this.confirmDiscard())) return;
    path ??= (await os.chooseProject()) ?? undefined;
    if (!path) return;
    try {
      this.#load(core.parseProject(await os.readText(path)), path);
    } catch (e) {
      this.fail(`Couldn't open ${os.baseName(path)}: ${message(e)}`);
    }
  }

  #load(p: ProjectFile, path: string | null) {
    void transcriber.stopAll();
    similar.reset();
    this.project = p;
    this.path = path;
    this.dirty = false;
    this.#undo = [];
    this.#redo = [];
    this.selectedSegID = this.selectedQuoteID = this.rangeEndID = null;
    this.selection = null;
    this.caret = null;
    this.searchText = "";
    this.recentCodeIDs = [];
    this.page = p.documents.length ? { kind: "document", id: p.documents[0].id } : { kind: "overview" };
    os.setTitle(`${this.title} — Hark`);
  }

  async save(as = false): Promise<boolean> {
    let path = this.path;
    if (!path || as) path = await os.chooseSaveLocation(`${this.title}.hark`, "hark", "Hark project");
    if (!path) return false;
    try {
      core.updateRelativeMedia(this.project, path);
      await os.writeText(path, core.serializeProject(this.project));
      this.path = path;
      this.dirty = false;
      os.setTitle(`${this.title} — Hark`);
      return true;
    } catch (e) {
      this.fail(message(e));
      return false;
    }
  }

  /** Saves quietly every 30 seconds once the project has a file. */
  async autosave() {
    if (this.dirty && this.path && !this.busy) await this.save();
  }

  async importFiles(paths?: string[]) {
    paths ??= await os.chooseFiles();
    if (!paths.length) return;
    const projects = paths.filter((p) => p.toLowerCase().endsWith(".hark"));
    if (projects.length) return this.openProject(projects[0]);
    this.busy = true;
    const failed: string[] = [];
    let last: string | undefined;
    for (const path of paths) {
      const ext = path.split(".").pop()?.toLowerCase() ?? "";
      if (os.RECORDINGS.includes(ext)) {
        this.checkpoint();
        const doc = core.addRecording(this.project, os.stripExt(os.baseName(path)), path);
        transcriber.enqueue({ docID: doc.id, path });
        last = doc.id;
        continue;
      }
      if (!os.IMPORTABLE.includes(ext)) {
        failed.push(`${os.baseName(path)} isn't something Hark can import (recordings, Word, OpenDocument, PDF or text).`);
        continue;
      }
      try {
        const passages = await os.importDocument(path);
        this.checkpoint();
        last = core.addDocument(this.project, os.stripExt(os.baseName(path)), path, passages).id;
      } catch (e) {
        failed.push(message(e));
      }
    }
    this.busy = false;
    if (last) this.open({ kind: "document", id: last });
    if (failed.length) this.fail(failed.join(" "));
  }

  /** Transcribes (again) a document's recording. */
  async transcribe(docID: string) {
    const doc = core.findDoc(this.project, docID);
    if (!doc) return;
    const path = await this.mediaPath(doc);
    if (!path) { this.fail(`Hark can't find the recording for ${doc.name}.`); return; }
    transcriber.enqueue({ docID, path });
  }

  /** The recording's path on this computer, if it can be found. */
  async mediaPath(doc: core.Doc): Promise<string | null> {
    for (const c of core.mediaCandidates(doc, this.path)) if (await os.mediaURL([c])) return c;
    return null;
  }

  // ── Navigation ──────────────────────────────────────────────────────────

  open(page: Page) {
    this.page = page;
    this.selection = null;
    this.selectedQuoteID = null;
    this.rangeEndID = null;
    if (page.kind !== "document") this.selectedSegID = null;
  }

  selectSegment(segID: string | null) {
    if (this.selectedSegID !== segID) { this.selectedQuoteID = null; this.rangeEndID = null; }
    this.selectedSegID = segID;
  }

  /** Shift-click: select every passage from the selected one to this one. */
  extendSelection(segID: string) {
    if (!this.selectedSegID) { this.selectSegment(segID); return; }
    this.rangeEndID = segID === this.selectedSegID ? null : segID;
    this.selectedQuoteID = null;
    this.selection = null;
  }

  /** Shift+Alt+Ctrl+↑/↓: grow or shrink the run of selected passages. */
  extendSelectionBy(delta: number) {
    const list = this.visibleSegments;
    const i = list.findIndex((s) => s.id === (this.rangeEndID ?? this.selectedSegID));
    if (i < 0) { this.moveSelection(delta); return; }
    const end = list[Math.max(0, Math.min(list.length - 1, i + delta))];
    this.extendSelection(end.id);
    this.reveal = end.id;
  }

  showInContext(q: Quotation) {
    this.open({ kind: "document", id: q.documentID });
    this.selectedSegID = q.segmentID;
    this.selectedQuoteID = q.id;
    this.reveal = q.segmentID;
  }

  /** Opens a document at one of its passages. */
  revealSegment(docID: string, segID: string) {
    this.open({ kind: "document", id: docID });
    this.selectedSegID = segID;
    this.reveal = segID;
  }

  moveSelection(delta: number) {
    const list = this.visibleSegments;
    if (!list.length) return;
    const i = list.findIndex((s) => s.id === this.selectedSegID);
    const next = list[Math.max(0, Math.min(list.length - 1, i < 0 ? 0 : i + delta))];
    this.selectSegment(next.id);
    this.reveal = next.id;
  }

  // ── Speakers ────────────────────────────────────────────────────────────

  /** The passages a speaker shortcut labels: the selection, or with nothing selected, the one being heard. */
  get speakerTargets(): string[] {
    const ids = this.selectedSegIDs;
    if (ids.length) return ids;
    const playing = this.playingSegment;
    return playing ? [playing.id] : [];
  }

  /** Labels passages (the selection by default) as one undo step. */
  setSpeaker(name: string, ids = this.speakerTargets) {
    if (!ids.length) return;
    this.edit((p) => core.setSpeakers(p, ids, name));
  }

  /** Ctrl+1–9 (⌘ on a Mac): label the selected passages with the document's nth speaker (the
   *  next number up starts a new one), then move to the next passage, ready for the next label. */
  labelSpeaker(n: number) {
    const doc = this.currentDoc;
    if (!doc) return;
    const ids = this.speakerTargets;
    if (!ids.length) { this.say("Select a passage to label who's speaking."); return; }
    const name = core.speakerForKey(doc, n);
    if (!name) {
      const count = core.speakersIn(doc).length;
      this.say(`This document has ${count} speaker${count === 1 ? "" : "s"}. Press ${os.mod}${count + 1} to add speaker ${count + 1}.`);
      return;
    }
    this.setSpeaker(name, ids);
    if (!this.selectedSegID) return; // labelling what's playing: stay with the recording
    const list = this.visibleSegments;
    const last = list.findIndex((s) => s.id === ids[ids.length - 1]);
    const next = list[last + 1];
    if (next) { this.selectSegment(next.id); this.reveal = next.id; }
    else this.rangeEndID = null;
  }

  /** Splits the selected passage where its text was last clicked, or else at the playhead. */
  splitHere() {
    const found = this.selectedSegment;
    if (!found) return;
    const { seg, doc } = found;
    let at: number | null = this.caret?.segID === seg.id ? core.wordStart(seg.text, this.caret.offset) : null;
    if (at != null && (at <= 0 || at >= seg.text.length)) at = null;
    if (at == null && player.docID === doc.id) at = core.splitOffsetAt(seg, player.time);
    if (at == null) { this.say("Click in the passage where it should break, or play the recording to that point, then split."); return; }
    this.edit((p) => {
      const tail = core.splitSegment(p, seg.id, at);
      if (tail) { this.selectSegment(tail.id); this.reveal = tail.id; }
    });
    this.caret = null;
  }

  say(text: string) { this.notice = { text }; }
  fail(text: string) { this.notice = { text, error: true }; }

  setAppearance(a: Appearance) {
    this.appearance = a;
    localStorage.setItem("appearance", a);
  }

  // ── Coding ──────────────────────────────────────────────────────────────

  openPicker(target?: PickerTarget) {
    if (target) { this.picker = target; return; }
    if (this.selection?.length) this.picker = { kind: "selection", ...this.selection };
    else if (this.selectedQuoteID) this.picker = { kind: "quotation", id: this.selectedQuoteID };
    else if (this.selectedSegID) this.picker = { kind: "passage", segID: this.selectedSegID };
  }

  /** Applies a code (by id, or by name, creating it) to the picker's target. */
  applyCode(nameOrID: { id: string } | { name: string }, target = this.picker) {
    if (!target) return;
    this.checkpoint();
    const p = this.project;
    const code = "id" in nameOrID ? core.findCode(p, nameOrID.id)! : core.codeNamed(p, nameOrID.name, this.pickerGroupID ?? undefined);
    let q: Quotation | undefined;
    if (target.kind === "search") {
      const n = core.autoCode(p, target.term, code.id);
      this.say(`Coded ${n} sentence${n === 1 ? "" : "s"} containing “${target.term}” as ${code.name}.`);
    } else if (target.kind === "selection") q = core.applyCode(p, target.segID, target.location, target.length, code.id);
    else if (target.kind === "passage") {
      const seg = core.findSegment(p, target.segID)?.seg;
      if (seg) q = core.applyCode(p, seg.id, 0, seg.text.length, code.id);
    } else {
      q = p.quotations.find((x) => x.id === target.id);
      if (q && !q.codeIDs.includes(code.id)) q.codeIDs.push(code.id);
    }
    this.recentCodeIDs = [code.id, ...this.recentCodeIDs.filter((id) => id !== code.id)].slice(0, 12);
    this.picker = null;
    this.selection = null;
    if (q) { this.selectedSegID = q.segmentID; this.selectedQuoteID = q.id; }
    window.getSelection()?.removeAllRanges();
  }

  /** Code All Matches: pick a code for every sentence containing the search term. */
  beginAutoCode() {
    const term = this.searchText.trim();
    if (core.searchMatches(this.project, term).length) this.picker = { kind: "search", term };
  }

  newCode() {
    this.checkpoint();
    const name = core.uniqueName(this.project.codes.map((c) => c.name), "New Code");
    const code = core.codeNamed(this.project, name);
    this.open({ kind: "code", id: code.id });
    return code;
  }

  newGroup() {
    this.checkpoint();
    const name = core.uniqueName(this.project.groups.map((g) => g.name), "New Group");
    const g = core.createGroup(this.project, name);
    this.open({ kind: "group", id: g.id });
    return g;
  }

  /** Runs an edit as one undo step. */
  edit(fn: (p: ProjectFile) => void) {
    this.checkpoint();
    fn(this.project);
    this.#validateSelection();
  }

  /** An edit made while typing in a field: one undo step per field. */
  type(key: string, fn: (p: ProjectFile) => void) {
    this.typingCheckpoint(key);
    fn(this.project);
  }

  /** A Word report for some codes: one code, a group's codes, or all of them. */
  async exportReport(codeIDs: string[], title?: string) {
    const name = title ?? (codeIDs.length === 1 ? core.findCode(this.project, codeIDs[0])?.name ?? "Code" : `${this.title} – Codes`);
    const path = await os.chooseSaveLocation(`${name.replace(/[\\/:*?"<>|]/g, "-")}.docx`, "docx", "Word document");
    if (!path) return;
    try {
      await os.writeBytes(path, reportDocx(this.project, codeIDs, name, this.title));
      this.say(`Exported ${os.baseName(path)}.`);
    } catch (e) {
      this.fail(message(e));
    }
  }

  async exportCSV(kind: "quotations" | "codebook") {
    const name = `${this.title} ${kind === "quotations" ? "Quotations" : "Codebook"}.csv`;
    const path = await os.chooseSaveLocation(name, "csv", "CSV spreadsheet");
    if (!path) return;
    const csv = kind === "quotations" ? core.quotationsCSV(this.project) : core.codebookCSV(this.project);
    try {
      await os.writeText(path, "﻿" + csv); // BOM so Excel reads UTF-8
      this.say(`Exported ${os.baseName(path)}.`);
    } catch (e) {
      this.fail(message(e));
    }
  }
}

const message = (e: unknown) => (e instanceof Error ? e.message : String(e));

export const app = new App();
(globalThis as any).__harkApp = app;
