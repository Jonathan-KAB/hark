// The app's state: the open project, what's selected, undo, saving. Components read from
// `app` and call its methods; the project edits themselves live in core.ts.
import * as core from "./core";
import type { Code, ProjectFile, Quotation } from "./core";
import * as os from "./platform";
import { transcriber } from "./transcriber.svelte";

export type Page =
  | { kind: "overview" }
  | { kind: "document"; id: string }
  | { kind: "code"; id: string }
  | { kind: "group"; id: string };

/** What the code picker will code. */
export type PickerTarget =
  | { kind: "selection"; segID: string; location: number; length: number }
  | { kind: "passage"; segID: string }
  | { kind: "quotation"; id: string };

export type Appearance = "system" | "light" | "dark";

const UNDO_LIMIT = 100;

class App {
  project = $state<ProjectFile>(core.emptyProject());
  path = $state<string | null>(null);
  dirty = $state(false);
  page = $state<Page>({ kind: "overview" });
  selectedSegID = $state<string | null>(null);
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
    this.project = p;
    this.path = path;
    this.dirty = false;
    this.#undo = [];
    this.#redo = [];
    this.selectedSegID = this.selectedQuoteID = null;
    this.selection = null;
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
    if (page.kind !== "document") this.selectedSegID = null;
  }

  selectSegment(segID: string | null) {
    if (this.selectedSegID !== segID) this.selectedQuoteID = null;
    this.selectedSegID = segID;
  }

  showInContext(q: Quotation) {
    this.open({ kind: "document", id: q.documentID });
    this.selectedSegID = q.segmentID;
    this.selectedQuoteID = q.id;
    this.reveal = q.segmentID;
  }

  moveSelection(delta: number) {
    const doc = this.currentDoc;
    if (!doc?.segments.length) return;
    const i = doc.segments.findIndex((s) => s.id === this.selectedSegID);
    const next = doc.segments[Math.max(0, Math.min(doc.segments.length - 1, i < 0 ? 0 : i + delta))];
    this.selectSegment(next.id);
    this.reveal = next.id;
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
    if (target.kind === "selection") q = core.applyCode(p, target.segID, target.location, target.length, code.id);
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
