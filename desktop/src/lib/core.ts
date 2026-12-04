// The .hark project format and the edits made to it. Plain TypeScript with no UI,
// so it can be tested with Node (see tests/core.test.ts).
//
// The format is shared with the Mac app (Sources/HarkCore/Models.swift). Rules that keep
// the two compatible:
//  - Quotation ranges are UTF-16 offsets. JavaScript strings are UTF-16 too, so
//    string indexes and .length can be used directly.
//  - Dates are ISO 8601 *without* fractional seconds: the Mac app can't read "…T10:00:00.000Z".
//  - UUIDs are written in upper case, as Swift does.
//  - Fields this app doesn't use (word timings, media paths, codeIDs from v1) are kept
//    untouched, because objects are edited in place rather than rebuilt.

export interface Word { w: string; s: number; e: number }

export interface Segment {
  id: string;
  start: number;
  end: number;
  text: string;
  speaker?: string;
  memo?: string;
  page?: number;
  words?: Word[];
  [extra: string]: unknown;
}

export interface Code {
  id: string;
  name: string;
  colorIndex: number;
  definition?: string;
  groupID?: string;
  [extra: string]: unknown;
}

export interface CodeGroup {
  id: string;
  name: string;
  memo?: string;
  [extra: string]: unknown;
}

export interface Quotation {
  id: string;
  documentID: string;
  segmentID: string;
  location: number;
  length: number;
  text: string;
  codeIDs: string[];
  comment: string;   // always written: the Mac app requires it
  created: string;
  [extra: string]: unknown;
}

export interface Doc {
  id: string;
  name: string;
  kind: "transcript" | "text";
  mediaPath?: string;
  mediaRelativePath?: string;
  sourcePath?: string;
  segments: Segment[];
  memo: string;      // always written: the Mac app requires it
  added: string;
  [extra: string]: unknown;
}

export interface ProjectFile {
  version: number;
  documents: Doc[];
  codes: Code[];
  groups: CodeGroup[];
  quotations: Quotation[];
  localeID: string;
  researchQuestion: string;
  [extra: string]: unknown;
}

/** What the Rust importer returns for each paragraph. */
export interface ImportedPassage { text: string; speaker: string; page: number | null }

export const PALETTE = ["#ff3b30", "#ff9500", "#ffcc00", "#34c759", "#00c7be", "#30b0c7", "#007aff", "#5856d6", "#af52de", "#ff2d55"];
export const PALETTE_NAMES = ["Red", "Orange", "Yellow", "Green", "Mint", "Teal", "Blue", "Indigo", "Purple", "Pink"];

export const uuid = () => crypto.randomUUID().toUpperCase();
export const now = () => new Date().toISOString().replace(/\.\d{3}Z$/, "Z");
export const colorOf = (c: Code) => PALETTE[((c.colorIndex % PALETTE.length) + PALETTE.length) % PALETTE.length];

export function emptyProject(): ProjectFile {
  return { version: 2, documents: [], codes: [], groups: [], quotations: [], localeID: "en-US", researchQuestion: "" };
}

/** Reads a project, filling in defaults the way the Mac app does. Version 1 files are upgraded. */
export function parseProject(json: string): ProjectFile {
  const raw = JSON.parse(json);
  if (!Array.isArray(raw.documents)) {
    if (Array.isArray(raw.segments)) return upgradeV1(raw);
    throw new Error("This isn't a Hark project.");
  }
  const p: ProjectFile = {
    ...raw,
    version: raw.version ?? 2,
    codes: raw.codes ?? [],
    groups: raw.groups ?? [],
    quotations: raw.quotations ?? [],
    localeID: raw.localeID ?? "en-US",
    researchQuestion: raw.researchQuestion ?? "",
  };
  for (const d of p.documents) {
    d.id ??= uuid();
    d.segments ??= [];
    d.added ??= now();
    d.memo ??= "";
    d.kind ??= "text";
    for (const s of d.segments) { s.id ??= uuid(); s.start ??= 0; s.end ??= 0; }
  }
  for (const c of p.codes) { c.id ??= uuid(); c.colorIndex ??= 0; }
  for (const q of p.quotations) { q.id ??= uuid(); q.comment ??= ""; q.created ??= now(); q.codeIDs ??= []; }
  const groupIDs = new Set(p.groups.map((g) => g.id));
  for (const c of p.codes) if (c.groupID && !groupIDs.has(c.groupID)) delete c.groupID;
  return p;
}

function upgradeV1(v1: any): ProjectFile {
  const name = (v1.sourceName ?? "Transcript").replace(/\.[^.]+$/, "");
  const doc: Doc = { id: uuid(), name, kind: "transcript", mediaPath: v1.mediaPath, segments: v1.segments, memo: "", added: now() };
  const quotations: Quotation[] = [];
  for (const s of doc.segments) {
    s.id ??= uuid();
    const ids: string[] = (s.codeIDs as string[]) ?? [];
    if (ids.length) {
      quotations.push({ id: uuid(), documentID: doc.id, segmentID: s.id, location: 0, length: s.text.length,
                        text: s.text, codeIDs: ids, comment: "", created: now() });
    }
    delete s.codeIDs;
  }
  return { version: 2, documents: [doc], codes: v1.codes ?? [], groups: [], quotations, localeID: v1.localeID ?? "en-US", researchQuestion: "" };
}

/** Pretty JSON with sorted keys, like the Mac app writes, so saved files diff cleanly. */
export function serializeProject(p: ProjectFile): string {
  return JSON.stringify(sortKeys(stripEmpty(p)), null, 2);
}

function sortKeys(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === "object") {
    const out: Record<string, unknown> = {};
    for (const k of Object.keys(v).sort()) out[k] = sortKeys((v as Record<string, unknown>)[k]);
    return out;
  }
  return v;
}

/** Leaves out empty optional fields, as the Mac app does (it reads them back as defaults). */
function stripEmpty(p: ProjectFile): ProjectFile {
  const copy = $unproxy(p);
  for (const d of copy.documents) {
    for (const s of d.segments) {
      if (!s.speaker) delete s.speaker;
      if (!s.memo) delete s.memo;
      if (s.page == null) delete s.page;
      if (!s.words?.length) delete s.words;
    }
  }
  return copy;
}

/** Svelte state proxies can't be structured-cloned; a JSON round trip gives a plain copy. */
function $unproxy<T>(v: T): T { return JSON.parse(JSON.stringify(v)); }

// ── Lookups ──────────────────────────────────────────────────────────────

export const findDoc = (p: ProjectFile, id: string) => p.documents.find((d) => d.id === id);
export const findCode = (p: ProjectFile, id: string) => p.codes.find((c) => c.id === id);
export const findGroup = (p: ProjectFile, id: string) => p.groups.find((g) => g.id === id);

export function findSegment(p: ProjectFile, segID: string): { doc: Doc; seg: Segment; index: number } | undefined {
  for (const doc of p.documents) {
    const index = doc.segments.findIndex((s) => s.id === segID);
    if (index >= 0) return { doc, seg: doc.segments[index], index };
  }
}

export const quotationsIn = (p: ProjectFile, segID: string) => p.quotations.filter((q) => q.segmentID === segID);
export const quotationsWith = (p: ProjectFile, codeID: string) => p.quotations.filter((q) => q.codeIDs.includes(codeID));
export const codesIn = (p: ProjectFile, groupID: string) => p.codes.filter((c) => c.groupID === groupID);

/** Codes in reading order: each group's codes (alphabetical), then codes in no group. */
export function codesInBookOrder(p: ProjectFile): Code[] {
  const byName = (a: { name: string }, b: { name: string }) => a.name.localeCompare(b.name);
  const grouped = [...p.groups].sort(byName).flatMap((g) => codesIn(p, g.id).sort(byName));
  return [...grouped, ...p.codes.filter((c) => !c.groupID).sort(byName)];
}

/** "Interview 3, 12:04, Participant 2" or "Policy.pdf, p. 4". */
export function citation(p: ProjectFile, q: Quotation): string {
  const found = findSegment(p, q.segmentID);
  if (!found) return "";
  const { doc, seg } = found;
  const parts = [doc.name];
  if (seg.page) parts.push(`p. ${seg.page}`);
  else if (doc.kind === "transcript") parts.push(clock(seg.start));
  if (seg.speaker) parts.push(seg.speaker);
  return parts.join(", ");
}

export function clock(t: number): string {
  const s = Math.max(0, Math.floor(t));
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
  const mm = h ? String(m).padStart(2, "0") : String(m);
  return (h ? `${h}:` : "") + `${mm}:${String(sec).padStart(2, "0")}`;
}

// ── Edits ────────────────────────────────────────────────────────────────

export function addDocument(p: ProjectFile, name: string, sourcePath: string, passages: ImportedPassage[]): Doc {
  const doc: Doc = {
    id: uuid(), name, kind: "text", sourcePath, memo: "", added: now(),
    segments: passages.map((x) => ({
      id: uuid(), start: 0, end: 0, text: x.text, speaker: x.speaker,
      ...(x.page != null ? { page: x.page } : {}),
    })),
  };
  p.documents.push(doc);
  return doc;
}

export function deleteDocument(p: ProjectFile, docID: string) {
  p.documents = p.documents.filter((d) => d.id !== docID);
  p.quotations = p.quotations.filter((q) => q.documentID !== docID);
}

export function uniqueName(existing: string[], base: string): string {
  const taken = new Set(existing.map((n) => n.toLowerCase()));
  if (!taken.has(base.toLowerCase())) return base;
  for (let i = 2; ; i++) if (!taken.has(`${base} ${i}`.toLowerCase())) return `${base} ${i}`;
}

/** Finds a code by name (case-insensitive), or creates it. */
export function codeNamed(p: ProjectFile, name: string, groupID?: string): Code {
  const trimmed = name.trim();
  const existing = p.codes.find((c) => c.name.toLowerCase() === trimmed.toLowerCase());
  if (existing) return existing;
  const code: Code = { id: uuid(), name: trimmed, colorIndex: p.codes.length % PALETTE.length };
  if (groupID) code.groupID = groupID;
  p.codes.push(code);
  return code;
}

/** Codes a run of words. A quotation with exactly that range gets the code added; otherwise a new one is made. */
export function applyCode(p: ProjectFile, segID: string, location: number, length: number, codeID: string): Quotation | undefined {
  const found = findSegment(p, segID);
  if (!found || length <= 0) return;
  const text = found.seg.text.slice(location, location + length);
  const same = p.quotations.find((q) => q.segmentID === segID && q.location === location && q.length === length);
  if (same) {
    if (!same.codeIDs.includes(codeID)) same.codeIDs.push(codeID);
    return same;
  }
  const q: Quotation = { id: uuid(), documentID: found.doc.id, segmentID: segID, location, length, text, codeIDs: [codeID], comment: "", created: now() };
  p.quotations.push(q);
  return q;
}

/** Takes a code off a quotation; a quotation left with no codes is removed. */
export function removeCode(p: ProjectFile, quoteID: string, codeID: string) {
  const q = p.quotations.find((x) => x.id === quoteID);
  if (!q) return;
  q.codeIDs = q.codeIDs.filter((id) => id !== codeID);
  if (!q.codeIDs.length) p.quotations = p.quotations.filter((x) => x.id !== quoteID);
}

export function deleteCode(p: ProjectFile, codeID: string) {
  p.codes = p.codes.filter((c) => c.id !== codeID);
  for (const q of p.quotations) q.codeIDs = q.codeIDs.filter((id) => id !== codeID);
  p.quotations = p.quotations.filter((q) => q.codeIDs.length);
}

/** Merges `from` into `into`: its quotations get `into` instead. */
export function mergeCode(p: ProjectFile, from: string, into: string) {
  if (from === into) return;
  for (const q of p.quotations) {
    if (!q.codeIDs.includes(from)) continue;
    q.codeIDs = q.codeIDs.filter((id) => id !== from);
    if (!q.codeIDs.includes(into)) q.codeIDs.push(into);
  }
  p.codes = p.codes.filter((c) => c.id !== from);
}

export function createGroup(p: ProjectFile, name: string): CodeGroup {
  const existing = p.groups.find((g) => g.name.toLowerCase() === name.trim().toLowerCase());
  if (existing) return existing;
  const g: CodeGroup = { id: uuid(), name: name.trim() };
  p.groups.push(g);
  return g;
}

/** Deletes a group; its codes stay, ungrouped. */
export function deleteGroup(p: ProjectFile, groupID: string) {
  p.groups = p.groups.filter((g) => g.id !== groupID);
  for (const c of p.codes) if (c.groupID === groupID) delete c.groupID;
}

export function setGroup(p: ProjectFile, codeID: string, groupID: string | undefined) {
  const c = findCode(p, codeID);
  if (!c) return;
  if (groupID) c.groupID = groupID;
  else delete c.groupID;
}

/** Changes a passage's text, keeping its quotations on the same words (as the Mac app does). */
export function setText(p: ProjectFile, segID: string, text: string) {
  const found = findSegment(p, segID);
  if (!found || found.seg.text === text) return;
  found.seg.text = text;
  for (const q of quotationsIn(p, segID)) {
    if (q.location + q.length <= text.length && text.slice(q.location, q.location + q.length) === q.text) continue;
    const at = text.indexOf(q.text);
    if (at >= 0) {
      q.location = at;
    } else {
      // The quoted words themselves were edited: keep the span, refresh the copy.
      q.location = Math.min(q.location, text.length);
      q.length = Math.min(q.length, text.length - q.location);
      q.text = text.slice(q.location, q.location + q.length);
    }
  }
  p.quotations = p.quotations.filter((q) => !(q.segmentID === segID && q.length === 0));
}

export function renameSpeaker(p: ProjectFile, docID: string, from: string, to: string) {
  const doc = findDoc(p, docID);
  if (!doc || !to.trim()) return;
  for (const s of doc.segments) if ((s.speaker ?? "") === from) s.speaker = to.trim();
}

/** A document's speakers, in the order they first speak. Speaker 1 is pressed with Ctrl+1. */
export function speakersIn(doc: Doc): string[] {
  return [...new Set(doc.segments.map((s) => s.speaker ?? "").filter(Boolean))];
}

/** The speaker a number key labels passages with: an existing speaker, or for the next number
 *  up, a new one ("Speaker 3"). Null further on, so a skipped number doesn't make a speaker
 *  whose number won't match its place in the list. Same rule as the Mac (Models.swift). */
export function speakerForKey(doc: Doc, n: number): string | null {
  const list = speakersIn(doc);
  if (n < 1) return null;
  if (n <= list.length) return list[n - 1];
  if (n !== list.length + 1) return null;
  let k = n;
  while (list.includes(`Speaker ${k}`)) k++;
  return `Speaker ${k}`;
}

/** Labels several passages at once. */
export function setSpeakers(p: ProjectFile, segIDs: string[], speaker: string) {
  const ids = new Set(segIDs);
  for (const d of p.documents) for (const s of d.segments) if (ids.has(s.id)) s.speaker = speaker.trim();
}

/** The start of the word around a UTF-16 offset, so a click mid-word splits before the word. */
export function wordStart(text: string, at: number): number {
  while (at > 0 && /[\p{L}\p{N}'’-]/u.test(text[at - 1]) && /[\p{L}\p{N}'’-]/u.test(text[at] ?? "")) at--;
  return at;
}

/** Where to split a passage so the second half starts with the word being spoken at `t`
 *  (keeping a word on each side), as a UTF-16 offset. Null if `t` isn't inside it. */
export function splitOffsetAt(seg: Segment, t: number): number | null {
  if (!(t > seg.start + 0.1 && t < seg.end - 0.1)) return null;
  const words = timedWords(seg);
  if (words.length < 2) return null;
  let i = words.findIndex((w) => w.start >= t - 0.02);
  if (i < 0) i = words.length - 1;
  return words[Math.max(1, Math.min(words.length - 1, i))].from;
}

// ── Analysis ─────────────────────────────────────────────────────────────

/** Text runs of a passage, each with the quotations covering it, for tinting. */
export function runs(text: string, quotes: Quotation[]): { from: number; to: number; quotes: Quotation[] }[] {
  const cuts = new Set([0, text.length]);
  for (const q of quotes) {
    cuts.add(Math.max(0, Math.min(text.length, q.location)));
    cuts.add(Math.max(0, Math.min(text.length, q.location + q.length)));
  }
  const sorted = [...cuts].sort((a, b) => a - b);
  const out = [];
  for (let i = 0; i < sorted.length - 1; i++) {
    const from = sorted[i], to = sorted[i + 1];
    if (to <= from) continue;
    out.push({ from, to, quotes: quotes.filter((q) => q.location < to && q.location + q.length > from) });
  }
  return out;
}

/** How many quotations with each code come from each document. */
export function matrix(p: ProjectFile): Map<string, Map<string, number>> {
  const m = new Map<string, Map<string, number>>();
  for (const q of p.quotations) {
    for (const c of q.codeIDs) {
      const row = m.get(c) ?? new Map<string, number>();
      row.set(q.documentID, (row.get(q.documentID) ?? 0) + 1);
      m.set(c, row);
    }
  }
  return m;
}

/** Quotations with any code in the group (each quotation once). */
export function quotationsInGroup(p: ProjectFile, groupID: string): Quotation[] {
  const ids = new Set(codesIn(p, groupID).map((c) => c.id));
  return p.quotations.filter((q) => q.codeIDs.some((id) => ids.has(id)));
}

const csvCell = (v: string | number) => {
  const s = String(v);
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};

/** One row per quotation and code, for spreadsheets. */
export function quotationsCSV(p: ProjectFile): string {
  const rows = [["Code", "Group", "Quotation", "Document", "Speaker", "Page", "Time", "Comment"]];
  for (const c of codesInBookOrder(p)) {
    const group = c.groupID ? findGroup(p, c.groupID)?.name ?? "" : "";
    for (const q of quotationsWith(p, c.id)) {
      const found = findSegment(p, q.segmentID);
      if (!found) continue;
      const { doc, seg } = found;
      rows.push([c.name, group, q.text, doc.name, seg.speaker ?? "", seg.page ? String(seg.page) : "",
                 doc.kind === "transcript" ? clock(seg.start) : "", q.comment]);
    }
  }
  return rows.map((r) => r.map(csvCell).join(",")).join("\r\n") + "\r\n";
}

export function codebookCSV(p: ProjectFile): string {
  const rows = [["Code", "Group", "Definition", "Quotations", "Documents"]];
  for (const c of codesInBookOrder(p)) {
    const qs = quotationsWith(p, c.id);
    rows.push([c.name, c.groupID ? findGroup(p, c.groupID)?.name ?? "" : "", c.definition ?? "",
               String(qs.length), String(new Set(qs.map((q) => q.documentID)).size)]);
  }
  return rows.map((r) => r.map(csvCell).join(",")).join("\r\n") + "\r\n";
}

// ── Search & auto-coding ─────────────────────────────────────────────────

const fold = (s: string) => s.toLocaleLowerCase();
const sentenceSegmenter = typeof Intl !== "undefined" && "Segmenter" in Intl ? new Intl.Segmenter(undefined, { granularity: "sentence" }) : null;

/** Does a passage match a search (its text or its speaker)? Case doesn't matter. */
export function passageMatches(seg: Segment, term: string): boolean {
  const t = fold(term.trim());
  return !t || fold(seg.text).includes(t) || fold(seg.speaker ?? "").includes(t);
}

export interface SentenceMatch { docID: string; segID: string; location: number; length: number }

/** Every sentence in the project that contains `term` (at least two letters), as UTF-16 ranges
 *  without trailing spaces. Same rules as the Mac (searchMatches in ProjectModel+Editing.swift). */
export function searchMatches(p: ProjectFile, term: string): SentenceMatch[] {
  const t = fold(term.trim());
  if ([...t].length < 2) return [];
  const out: SentenceMatch[] = [];
  for (const doc of p.documents) {
    for (const seg of doc.segments) {
      if (!fold(seg.text).includes(t)) continue;
      const sentences = sentenceSegmenter
        ? [...sentenceSegmenter.segment(seg.text)].map((s) => ({ at: s.index, text: s.segment }))
        : [...seg.text.matchAll(/[^.!?]+[.!?]*\s*/g)].map((m) => ({ at: m.index!, text: m[0] }));
      for (const s of sentences) {
        if (!fold(s.text).includes(t)) continue;
        const trimmed = s.text.trimEnd(), lead = trimmed.length - trimmed.trimStart().length;
        if (trimmed.length - lead > 0) out.push({ docID: doc.id, segID: seg.id, location: s.at + lead, length: trimmed.length - lead });
      }
    }
  }
  return out;
}

/** Codes every sentence containing `term`. Returns how many sentences got the code. */
export function autoCode(p: ProjectFile, term: string, codeID: string): number {
  let added = 0;
  for (const m of searchMatches(p, term)) {
    const same = p.quotations.find((q) => q.segmentID === m.segID && q.location === m.location && q.length === m.length);
    if (same?.codeIDs.includes(codeID)) continue;
    applyCode(p, m.segID, m.location, m.length, codeID);
    added++;
  }
  return added;
}

// ── Passages ─────────────────────────────────────────────────────────────

/** Splits a passage at a UTF-16 offset. Quotations after the cut move to the new passage;
 *  ones spanning it are clipped (as on the Mac). Returns the new passage. */
export function splitSegment(p: ProjectFile, segID: string, at: number): Segment | undefined {
  const found = findSegment(p, segID);
  if (!found) return;
  const { doc, seg, index } = found;
  if (at <= 0 || at >= seg.text.length) return;
  const headText = seg.text.slice(0, at).trim();
  const tailRaw = seg.text.slice(at);
  const tailText = tailRaw.trimStart();
  const trimmed = tailRaw.length - tailText.length;

  // Recorded word timings go with their words: count the words before the cut.
  const words = seg.words ?? [];
  const headCount = (seg.text.slice(0, at).match(/[\p{L}\p{N}][\p{L}\p{N}'’-]*/gu) ?? []).length;
  const headWords = words.slice(0, headCount), tailWords = words.slice(headCount);
  let time = seg.start;
  if (tailWords.length) time = tailWords[0].s;
  else if (seg.end > seg.start) time = seg.start + ((seg.end - seg.start) * at) / Math.max(seg.text.length, 1);

  const tail: Segment = { id: uuid(), start: time, end: seg.end, text: tailText.trimEnd(), speaker: seg.speaker ?? "" };
  if (seg.page != null) tail.page = seg.page;
  if (tailWords.length) tail.words = tailWords;
  seg.text = headText;
  seg.end = time;
  if (words.length) seg.words = headWords;
  doc.segments.splice(index + 1, 0, tail);

  for (const q of quotationsIn(p, segID)) {
    if (q.location >= at) {
      q.segmentID = tail.id;
      q.location = Math.max(0, q.location - at - trimmed);
    } else if (q.location + q.length > headText.length) {
      q.length = Math.max(0, headText.length - q.location);
      q.text = headText.slice(q.location, q.location + q.length);
    }
  }
  p.quotations = p.quotations.filter((q) => q.length > 0);
  return tail;
}

export function mergeWithNext(p: ProjectFile, segID: string): boolean {
  const found = findSegment(p, segID);
  if (!found || found.index + 1 >= found.doc.segments.length) return false;
  const { doc, seg, index } = found;
  const [next] = doc.segments.splice(index + 1, 1);
  const joiner = seg.text && next.text ? " " : "";
  const offset = seg.text.length + joiner.length;
  seg.text = seg.text + joiner + next.text;
  seg.end = Math.max(seg.end, next.end);
  const words = [...(seg.words ?? []), ...(next.words ?? [])];
  if (words.length) seg.words = words;
  seg.memo = [seg.memo, next.memo].filter(Boolean).join("\n");
  for (const q of p.quotations) {
    if (q.segmentID === next.id) { q.segmentID = seg.id; q.location += offset; }
  }
  return true;
}

export function insertSegment(p: ProjectFile, docID: string, afterSegID: string | null): Segment | undefined {
  const doc = findDoc(p, docID);
  if (!doc) return;
  const i = afterSegID ? doc.segments.findIndex((s) => s.id === afterSegID) : doc.segments.length - 1;
  const prev = doc.segments[i];
  const seg: Segment = { id: uuid(), start: prev?.end ?? 0, end: prev?.end ?? 0, text: "", speaker: prev?.speaker ?? "" };
  if (prev?.page != null) seg.page = prev.page;
  doc.segments.splice(i + 1, 0, seg);
  return seg;
}

export function deleteSegment(p: ProjectFile, segID: string) {
  const found = findSegment(p, segID);
  if (!found) return;
  found.doc.segments.splice(found.index, 1);
  p.quotations = p.quotations.filter((q) => q.segmentID !== segID);
}

// ── Recordings ───────────────────────────────────────────────────────────

/** A transcript waiting for its recording to be transcribed. */
export function addRecording(p: ProjectFile, name: string, mediaPath: string): Doc {
  const doc: Doc = { id: uuid(), name, kind: "transcript", mediaPath, memo: "", added: now(), segments: [] };
  p.documents.push(doc);
  return doc;
}

export interface TranscribedPassage { start: number; end: number; text: string; words: Word[] }

/** Puts a finished transcription into its document. */
export function setTranscript(p: ProjectFile, docID: string, passages: TranscribedPassage[]) {
  const doc = findDoc(p, docID);
  if (!doc) return;
  doc.segments = passages.map((x) => ({
    id: uuid(), start: x.start, end: x.end, text: x.text, speaker: "",
    ...(x.words.length ? { words: x.words } : {}),
  }));
}

/** Where a document's recording might be: next to the project first (so a moved project
 *  folder still works, and a Mac project opens on Windows), then where it was found. */
export function mediaCandidates(doc: Doc, projectPath: string | null): string[] {
  const out: string[] = [];
  if (doc.mediaRelativePath && projectPath) {
    const dir = projectPath.replace(/[\\/][^\\/]*$/, "");
    const windows = projectPath.includes("\\") && !projectPath.includes("/");
    out.push(dir + (windows ? "\\" : "/") + (windows ? doc.mediaRelativePath.replaceAll("/", "\\") : doc.mediaRelativePath));
  }
  if (doc.mediaPath) out.push(doc.mediaPath);
  return out;
}

/** Records media paths relative to the project when the recording is inside its folder.
 *  Stored with forward slashes, as the Mac app does. */
export function updateRelativeMedia(p: ProjectFile, projectPath: string) {
  const dir = projectPath.replace(/[\\/][^\\/]*$/, "").replaceAll("\\", "/");
  for (const d of p.documents) {
    if (!d.mediaPath) continue;
    const m = d.mediaPath.replaceAll("\\", "/");
    if (m.toLowerCase().startsWith(dir.toLowerCase() + "/")) d.mediaRelativePath = m.slice(dir.length + 1);
    else delete d.mediaRelativePath;
  }
}

export interface TimedWord { from: number; to: number; start: number; end: number }

const wordSegmenter = typeof Intl !== "undefined" && "Segmenter" in Intl ? new Intl.Segmenter(undefined, { granularity: "word" }) : null;
const normalize = (s: string) => s.toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");

/** Each word of a passage's current text with when it was spoken. Recorded word times are
 *  matched in order against the text, so edits don't throw them off; words typed in later
 *  get times estimated from their neighbours. Same rules as the Mac app (Words.swift). */
export function timedWords(seg: Segment): TimedWord[] {
  const tokens: { from: number; to: number }[] = [];
  if (wordSegmenter) {
    for (const part of wordSegmenter.segment(seg.text)) {
      if (part.isWordLike) tokens.push({ from: part.index, to: part.index + part.segment.length });
    }
  } else {
    for (const m of seg.text.matchAll(/[\p{L}\p{N}'’]+/gu)) tokens.push({ from: m.index!, to: m.index! + m[0].length });
  }
  if (!tokens.length || !(seg.end > seg.start)) return [];

  const times: ([number, number] | null)[] = tokens.map(() => null);
  let t = 0;
  for (const w of seg.words ?? []) {
    const key = normalize(w.w);
    if (!key) continue;
    for (let j = t; j < Math.min(t + 6, tokens.length); j++) {
      if (normalize(seg.text.slice(tokens[j].from, tokens[j].to)) === key) { times[j] = [w.s, w.e]; t = j + 1; break; }
    }
  }

  const out: TimedWord[] = [];
  let i = 0;
  while (i < tokens.length) {
    const known = times[i];
    if (known) { out.push({ ...tokens[i], start: known[0], end: known[1] }); i++; continue; }
    let j = i;
    while (j < tokens.length && !times[j]) j++;
    const from = out.length ? out[out.length - 1].end : seg.start;
    const to = j < tokens.length ? times[j]![0] : seg.end;
    const lengths = tokens.slice(i, j).map((r) => r.to - r.from + 1);
    const total = lengths.reduce((a, b) => a + b, 0);
    let at = from;
    for (let k = i; k < j; k++) {
      const dur = (Math.max(0, to - from) * lengths[k - i]) / total;
      out.push({ ...tokens[k], start: at, end: at + dur });
      at += dur;
    }
    i = j;
  }
  return out;
}

/** The passage being spoken at time `t`. */
export function segmentAt(doc: Doc, t: number): Segment | undefined {
  let found: Segment | undefined;
  for (const s of doc.segments) {
    if (s.end <= s.start) continue;
    if (s.start <= t) found = s;
    if (s.start <= t && t < s.end) return s;
    if (s.start > t) break;
  }
  return found && t - found.end < 1.5 ? found : undefined;
}
