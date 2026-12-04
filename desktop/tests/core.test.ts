// Run with: node --test tests/   (Node 23+ runs TypeScript directly)
import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import * as core from "../src/lib/core.ts";

function sample() {
  const p = core.emptyProject();
  const doc = core.addDocument(p, "interview", "/tmp/interview.docx", [
    { text: "Can you tell me about your first year?", speaker: "Interviewer", page: null },
    { text: "Honestly it was overwhelming. I relied on my colleagues 😅 a lot.", speaker: "Participant 1", page: null },
  ]);
  return { p, doc };
}

test("coding a selection creates the code and a quotation", () => {
  const { p, doc } = sample();
  const seg = doc.segments[1];
  const at = seg.text.indexOf("overwhelming");
  const code = core.codeNamed(p, "Overwhelmed");
  const q = core.applyCode(p, seg.id, at, "overwhelming".length, code.id)!;
  assert.equal(q.text, "overwhelming");
  assert.equal(core.codeNamed(p, "overwhelmed").id, code.id, "names match regardless of case");
  const other = core.codeNamed(p, "Stress");
  assert.equal(core.applyCode(p, seg.id, at, 12, other.id)!.id, q.id, "same range adds to the same quotation");
  assert.deepEqual(q.codeIDs, [code.id, other.id]);
  core.removeCode(p, q.id, code.id);
  core.removeCode(p, q.id, other.id);
  assert.equal(p.quotations.length, 0, "a quotation with no codes goes away");
});

test("quotations follow their words when text is edited", () => {
  const { p, doc } = sample();
  const seg = doc.segments[1];
  const c = core.codeNamed(p, "Peer support");
  // The emoji is two UTF-16 units, as in Swift's NSRange.
  const at = seg.text.indexOf("colleagues 😅");
  const q = core.applyCode(p, seg.id, at, "colleagues 😅".length, c.id)!;
  assert.equal(q.length, 13);
  core.setText(p, seg.id, "Well, " + seg.text);
  assert.equal(q.location, at + 6);
  assert.equal(seg.text.slice(q.location, q.location + q.length), "colleagues 😅");
  core.setText(p, seg.id, "Gone.");
  assert.ok(q.length <= 5 && q.text === "Gone.".slice(q.location, q.location + q.length), "edited quote keeps its span");
});

test("groups, merge and delete", () => {
  const { p, doc } = sample();
  const g = core.createGroup(p, "Emotions");
  assert.equal(core.createGroup(p, "emotions").id, g.id);
  const a = core.codeNamed(p, "Overwhelmed", g.id), b = core.codeNamed(p, "Relief");
  core.applyCode(p, doc.segments[0].id, 0, 3, a.id);
  core.applyCode(p, doc.segments[0].id, 4, 3, b.id);
  assert.deepEqual(core.codesInBookOrder(p).map((c) => c.name), ["Overwhelmed", "Relief"]);
  assert.equal(core.quotationsInGroup(p, g.id).length, 1);
  core.mergeCode(p, b.id, a.id);
  assert.equal(core.quotationsWith(p, a.id).length, 2);
  core.deleteGroup(p, g.id);
  assert.equal(a.groupID, undefined, "codes survive their group");
  core.deleteCode(p, a.id);
  assert.equal(p.quotations.length, 0);
});

test("runs split text where quotations start and end", () => {
  const q = (location: number, length: number) => ({ location, length }) as core.Quotation;
  const r = core.runs("abcdefghij", [q(2, 4), q(4, 4)]);
  assert.deepEqual(r.map((x) => [x.from, x.to, x.quotes.length]), [[0, 2, 0], [2, 4, 1], [4, 6, 2], [6, 8, 1], [8, 10, 0]]);
});

test("saved files are what the Mac app expects", () => {
  const { p, doc } = sample();
  core.applyCode(p, doc.segments[0].id, 0, 3, core.codeNamed(p, "X").id);
  const json = core.serializeProject(p);
  const raw = JSON.parse(json);
  assert.match(raw.quotations[0].created, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/, "no fractional seconds");
  assert.equal(raw.quotations[0].comment, "");
  assert.equal(raw.documents[0].memo, "");
  assert.equal(raw.documents[0].segments[0].page, undefined);
  assert.equal(raw.codes[0].id, raw.codes[0].id.toUpperCase());
  assert.deepEqual(Object.keys(raw), Object.keys(raw).sort());
  const back = core.parseProject(json);
  assert.equal(back.quotations[0].text, "Can");
});

test("unknown fields such as word timings are kept", () => {
  const { p, doc } = sample();
  doc.segments[0].words = [{ w: "Can", s: 1.5, e: 1.75 }];
  (doc as any).mediaRelativePath = "Media/a.m4a";
  const back = core.parseProject(core.serializeProject(p));
  assert.deepEqual(back.documents[0].segments[0].words, [{ w: "Can", s: 1.5, e: 1.75 }]);
  assert.equal(back.documents[0].mediaRelativePath, "Media/a.m4a");
});

test("version 1 projects are upgraded", () => {
  const v1 = JSON.stringify({ sourceName: "talk.m4a", localeID: "en-GB", codes: [{ id: "C1", name: "A", colorIndex: 1 }],
                              segments: [{ start: 0, end: 2, text: "Hello", codeIDs: ["C1"] }] });
  const p = core.parseProject(v1);
  assert.equal(p.documents[0].name, "talk");
  assert.equal(p.quotations[0].text, "Hello");
  assert.equal(p.documents[0].segments[0].codeIDs, undefined);
});

test("CSV export quotes cells", () => {
  const { p, doc } = sample();
  core.applyCode(p, doc.segments[1].id, 0, 8, core.codeNamed(p, "Say, \"hi\"").id);
  const csv = core.quotationsCSV(p);
  assert.match(csv, /^Code,Group,Quotation/);
  assert.match(csv, /"Say, ""hi""",,Honestly,interview,Participant 1,,,/);
});

// The real check: the Mac app's own loader reads what this app writes, and its re-save
// reads back here unchanged. HARK_SWIFT_LOADER is built by scripts/test-desktop.sh.
test("round trip through the Mac app's Swift loader", { skip: !process.env.HARK_SWIFT_LOADER }, () => {
  const { p, doc } = sample();
  const g = core.createGroup(p, "Emotions");
  const q = core.applyCode(p, doc.segments[1].id, 0, 8, core.codeNamed(p, "Honest", g.id).id)!;
  q.comment = "Note";
  const dir = process.env.HARK_TMP ?? "/tmp";
  writeFileSync(`${dir}/rt.hark`, core.serializeProject(p));
  execFileSync(process.env.HARK_SWIFT_LOADER!, [`${dir}/rt.hark`, `${dir}/rt2.hark`]);
  assert.ok(existsSync(`${dir}/rt2.hark`));
  const back = core.parseProject(readFileSync(`${dir}/rt2.hark`, "utf8"));
  assert.equal(back.quotations[0].text, "Honestly");
  assert.equal(back.quotations[0].comment, "Note");
  assert.equal(back.codes[0].groupID, g.id);
  assert.equal(back.documents[0].segments[1].speaker, "Participant 1");
});

test("split moves quotations and word timings to the new passage", () => {
  const { p, doc } = sample();
  const seg = doc.segments[1];
  seg.start = 10; seg.end = 20;
  seg.words = seg.text.split(" ").map((w, i) => ({ w, s: 10 + i, e: 10.5 + i }));
  const total = seg.words.length;
  const c = core.codeNamed(p, "A");
  const before = core.applyCode(p, seg.id, 0, 8, c.id)!;                      // "Honestly"
  const at = seg.text.indexOf("I relied");
  const after = core.applyCode(p, seg.id, seg.text.indexOf("colleagues"), 10, c.id)!;
  const spanning = core.applyCode(p, seg.id, seg.text.indexOf("overwhelming"), at - seg.text.indexOf("overwhelming") + 1, c.id)!;
  const tail = core.splitSegment(p, seg.id, at)!;
  assert.equal(seg.text as string, "Honestly it was overwhelming.");
  assert.equal(tail.text, "I relied on my colleagues 😅 a lot.");
  assert.equal(before.segmentID, seg.id);
  assert.equal(after.segmentID, tail.id);
  assert.equal(tail.text.slice(after.location, after.location + after.length), "colleagues");
  assert.equal(spanning.text, "overwhelming.");
  assert.equal(seg.words!.length, 4);
  assert.equal(tail.words![0].w, "I");
  assert.equal(tail.start, seg.end);
  assert.ok(core.mergeWithNext(p, seg.id));
  assert.equal(seg.text as string, "Honestly it was overwhelming. I relied on my colleagues 😅 a lot.");
  assert.equal(seg.text.slice(after.location, after.location + after.length), "colleagues");
  assert.equal(after.segmentID, seg.id);
  assert.equal(seg.words!.length, total, "merge rejoins every word timing");
});

test("insert and delete passages", () => {
  const { p, doc } = sample();
  const added = core.insertSegment(p, doc.id, doc.segments[0].id)!;
  assert.equal(doc.segments[1].id, added.id);
  assert.equal(added.speaker, "Interviewer");
  core.applyCode(p, doc.segments[2].id, 0, 3, core.codeNamed(p, "A").id);
  core.deleteSegment(p, doc.segments[2].id);
  assert.equal(doc.segments.length, 2);
  assert.equal(p.quotations.length, 0, "deleting a passage removes its quotations");
});

test("speakers are numbered in the order they first speak, and number keys add the next one", () => {
  const p = core.emptyProject();
  const doc = core.addDocument(p, "call", "/tmp/call.txt", ["One", "Two", "Three", "Four"].map((text) => ({ text, speaker: "", page: null })));
  assert.deepEqual(core.speakersIn(doc), []);
  assert.equal(core.speakerForKey(doc, 1), "Speaker 1");
  assert.equal(core.speakerForKey(doc, 2), null, "a skipped number makes no speaker");
  core.setSpeakers(p, [doc.segments[1].id], "Interviewer");
  core.setSpeakers(p, [doc.segments[2].id, doc.segments[3].id], "Speaker 2");
  assert.deepEqual(core.speakersIn(doc), ["Interviewer", "Speaker 2"]);
  assert.equal(core.speakerForKey(doc, 2), "Speaker 2");
  assert.equal(core.speakerForKey(doc, 3), "Speaker 3");
  core.setSpeakers(p, [doc.segments[1].id], "Speaker 2");
  assert.equal(core.speakerForKey(doc, 2), "Speaker 3", "a new speaker's name doesn't repeat one in use");
  core.setSpeakers(p, [doc.segments[3].id], " ");
  assert.equal(doc.segments[3].speaker, "", "a speaker can be cleared");
  assert.equal(JSON.parse(core.serializeProject(p)).documents[0].segments[3].speaker, undefined, "an empty speaker isn't saved");
});

test("splits land on word boundaries, at the click or the playhead", () => {
  const seg: core.Segment = { id: "S", start: 0, end: 4, text: "Hello there my friend",
    words: [{ w: "Hello", s: 0, e: 1 }, { w: "there", s: 1, e: 2 }, { w: "my", s: 2, e: 3 }, { w: "friend", s: 3, e: 4 }] };
  assert.equal(core.wordStart(seg.text, 8), 6, "mid-word snaps to the word's start");
  assert.equal(core.wordStart(seg.text, 6), 6, "a word's start stays put");
  assert.equal(core.splitOffsetAt(seg, 2.1), seg.text.indexOf("friend"), "the playhead splits before the next word");
  assert.equal(core.splitOffsetAt(seg, 0.05), null, "not at the very start");
  assert.equal(core.splitOffsetAt(seg, 9), null, "not outside the passage");
});

test("code all matches codes each whole sentence containing the term, in every document", () => {
  const { p, doc } = sample();
  const other = core.addDocument(p, "notes", "/tmp/notes.txt", [
    { text: "Colleagues helped. The rota didn't.  Nobody asked my COLLEAGUES either!", speaker: "", page: null },
  ]);
  const found = core.searchMatches(p, "colleagues");
  const text = (m: core.SentenceMatch) => core.findSegment(p, m.segID)!.seg.text.slice(m.location, m.location + m.length);
  assert.deepEqual(found.map(text), ["I relied on my colleagues 😅 a lot.", "Colleagues helped.", "Nobody asked my COLLEAGUES either!"]);
  assert.equal(core.searchMatches(p, "c").length, 0, "one letter is too short to search for");
  const code = core.codeNamed(p, "Peer support");
  assert.equal(core.autoCode(p, "colleagues", code.id), 3);
  assert.equal(core.autoCode(p, "colleagues", code.id), 0, "coding again adds nothing");
  assert.equal(p.quotations.filter((q) => q.documentID === other.id).length, 2);
  assert.ok(p.quotations.every((q) => q.text === core.findSegment(p, q.segmentID)!.seg.text.slice(q.location, q.location + q.length)));
  assert.ok(core.passageMatches(doc.segments[0], "INTERVIEWER"), "the speaker is searched too");
  assert.ok(!core.passageMatches(doc.segments[0], "colleagues"));
});

test("the Word report lists each group's codes with every quotation and its source", async () => {
  const docx = await import("../src/lib/docx.ts");
  const { p, doc } = sample();
  p.researchQuestion = "How do new staff cope?";
  const g = core.createGroup(p, "Emotions");
  g.memo = "How people felt.";
  const over = core.codeNamed(p, "Overwhelmed", g.id);
  over.definition = "Too much at once";
  const loose = core.codeNamed(p, "Questions");
  const seg = doc.segments[1];
  const q = core.applyCode(p, seg.id, seg.text.indexOf("overwhelming"), "overwhelming".length, over.id)!;
  q.comment = "Strong <word> & tone";
  core.applyCode(p, doc.segments[0].id, 0, 7, loose.id);
  const paras = docx.reportParagraphs(p, [over.id, loose.id], "Study – Codes", "Study", new Date(2026, 11, 4));
  assert.deepEqual(paras.map((x) => x.text).filter(Boolean), [
    "Study – Codes",
    "Study · 1 document · exported " + new Date(2026, 11, 4).toLocaleDateString(undefined, { year: "numeric", month: "long", day: "numeric" }),
    "Research question: How do new staff cope?",
    "EMOTIONS", "How people felt.",
    "Overwhelmed", "1 quotation in 1 document", "Definition: Too much at once",
    "“overwhelming”", "— interview, Participant 1", "Comment: Strong <word> & tone",
    "UNGROUPED CODES",
    "Questions", "1 quotation in 1 document", "“Can you”", "— interview, Interviewer",
  ]);
  assert.ok(!docx.reportParagraphs(p, [over.id], "Overwhelmed", "Study").some((x) => x.text === "EMOTIONS"), "a one-code report has no group heading");

  const bytes = docx.reportDocx(p, [over.id, loose.id], "Study – Codes", "Study");
  assert.equal(docx.crc32(new TextEncoder().encode("123456789")), 0xcbf43926, "standard CRC-32");
  const { mkdtempSync } = await import("node:fs");
  const { tmpdir } = await import("node:os");
  const dir = mkdtempSync(`${process.env.HARK_TMP ?? tmpdir()}/report-`);
  const file = `${dir}/report.docx`;
  writeFileSync(file, bytes);
  const has = (cmd: string) => { try { execFileSync("which", [cmd]); return true; } catch { return false; } };
  if (has("unzip")) {
    execFileSync("unzip", ["-tq", file]);
    const xml = execFileSync("unzip", ["-p", file, "word/document.xml"]).toString();
    assert.ok(xml.includes("Strong &lt;word&gt; &amp; tone"), "text is escaped for XML");
  }
  if (has("textutil")) {
    // macOS's own Word reader opens it.
    const text = execFileSync("textutil", ["-convert", "txt", "-stdout", file]).toString();
    assert.ok(text.includes("“overwhelming”") && text.includes("— interview, Participant 1") && text.includes("UNGROUPED CODES"), text);
  }
});
