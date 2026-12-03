import { test } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import * as core from "../src/lib/core.ts";

const words = [
  { w: "Honestly,", s: 0.54, e: 0.98 }, { w: "it", s: 0.98, e: 1.16 }, { w: "was", s: 1.16, e: 1.82 },
  { w: "overwhelming.", s: 1.82, e: 2.44 },
];

function transcript() {
  const p = core.emptyProject();
  const doc = core.addRecording(p, "Interview 1", "/data/Study/Interview 1.m4a");
  core.setTranscript(p, doc.id, [
    { start: 0, end: 2.6, text: "Honestly, it was overwhelming.", words },
    { start: 3, end: 7, text: "Nobody explained how the scheduling system worked.", words: [] },
  ]);
  return { p, doc };
}

test("a recording becomes a transcript document", () => {
  const { p, doc } = transcript();
  assert.equal(doc.kind, "transcript");
  assert.equal(doc.segments.length, 2);
  assert.deepEqual(doc.segments[0].words, words);
  assert.equal(doc.segments[1].words, undefined, "no empty word lists");
  const saved = JSON.parse(core.serializeProject(p));
  assert.equal(saved.documents[0].segments[0].words[3].w, "overwhelming.");
  assert.equal(saved.documents[0].mediaPath, "/data/Study/Interview 1.m4a");
});

test("word times follow the words through edits", () => {
  const { doc } = transcript();
  const seg = doc.segments[0];
  const t = core.timedWords(seg);
  assert.deepEqual(t.map((w) => seg.text.slice(w.from, w.to)), ["Honestly", "it", "was", "overwhelming"]);
  assert.equal(t[3].start, 1.82);
  seg.text = "Honestly, it really was overwhelming.";
  const edited = core.timedWords(seg);
  const really = edited.find((w) => seg.text.slice(w.from, w.to) === "really")!;
  assert.equal(edited.find((w) => seg.text.slice(w.from, w.to) === "overwhelming")!.start, 1.82, "known words keep their times");
  assert.ok(really.start >= 0.98 && really.end <= 1.16 + 1e-9, "a typed word gets a time between its neighbours");
  const untimed = core.timedWords(doc.segments[1]);
  assert.equal(untimed.length, 7);
  assert.ok(untimed[0].start === 3 && Math.abs(untimed[6].end - 7) < 1e-9, "without word times, the passage is shared out");
});

test("the passage playing at a time", () => {
  const { doc } = transcript();
  assert.equal(core.segmentAt(doc, 1)?.id, doc.segments[0].id);
  assert.equal(core.segmentAt(doc, 2.8)?.id, doc.segments[0].id, "a short pause keeps the last passage");
  assert.equal(core.segmentAt(doc, 5)?.id, doc.segments[1].id);
  assert.equal(core.segmentAt(doc, 30), undefined);
});

test("recordings inside the project folder are stored relative to it", () => {
  const { p, doc } = transcript();
  core.updateRelativeMedia(p, "/data/Study/Study.hark");
  assert.equal(doc.mediaRelativePath, "Interview 1.m4a");
  core.updateRelativeMedia(p, "/elsewhere/Study.hark");
  assert.equal(doc.mediaRelativePath, undefined);

  doc.mediaPath = "C:\\Users\\Ama\\Study\\Media\\Interview 1.m4a";
  core.updateRelativeMedia(p, "C:\\Users\\Ama\\Study\\Study.hark");
  assert.equal(doc.mediaRelativePath, "Media/Interview 1.m4a", "forward slashes, as the Mac writes");
});

test("a moved project finds its recording next to it first", () => {
  const { doc } = transcript();
  doc.mediaRelativePath = "Media/Interview 1.m4a";
  doc.mediaPath = "/Users/someone/Study/Media/Interview 1.m4a"; // where the Mac had it
  assert.deepEqual(core.mediaCandidates(doc, "D:\\Projects\\Study\\Study.hark"),
    ["D:\\Projects\\Study\\Media\\Interview 1.m4a", "/Users/someone/Study/Media/Interview 1.m4a"]);
  assert.deepEqual(core.mediaCandidates(doc, "/home/ama/Study/Study.hark")[0], "/home/ama/Study/Media/Interview 1.m4a");
});

test("a transcript made here opens in the Mac app with its word times", { skip: !process.env.HARK_SWIFT_LOADER }, () => {
  const { p, doc } = transcript();
  core.updateRelativeMedia(p, "/data/Study/Study.hark");
  core.applyCode(p, doc.segments[0].id, 17, 12, core.codeNamed(p, "Overwhelmed").id);
  const dir = process.env.HARK_TMP ?? "/tmp";
  writeFileSync(`${dir}/tr.hark`, core.serializeProject(p));
  execFileSync(process.env.HARK_SWIFT_LOADER!, [`${dir}/tr.hark`, `${dir}/tr2.hark`]);
  const back = core.parseProject(readFileSync(`${dir}/tr2.hark`, "utf8"));
  const d = back.documents[0];
  assert.equal(d.kind, "transcript");
  assert.equal(d.mediaRelativePath, "Interview 1.m4a");
  assert.equal(d.mediaPath, "/data/Study/Interview 1.m4a");
  assert.deepEqual(d.segments[0].words, words);
  assert.equal(d.segments[1].end, 7);
  assert.equal(back.quotations[0].text, "overwhelming");
});
