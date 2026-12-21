import { test } from "node:test";
import assert from "node:assert/strict";
import { inlineSpans, installerFor, isNewer, noteBlocks, releasesBetween, versionOf, type Release } from "../src/lib/updates.ts";

const release: Release = {
  tag_name: "v0.4.0", html_url: "https://github.com/Jonathan-KAB/hark/releases/tag/v0.4.0", body: "## What's new\n\n- **Faster** imports\n\n\n\n- `Ctrl+K` fix",
  assets: ["Hark.zip", "Hark-Windows-x64-setup.exe", "Hark-Windows-x64.msi", "Hark-Linux-amd64.deb", "Hark-Linux-x86_64.rpm", "Hark-Linux-x86_64.AppImage"]
    .map((name) => ({ name, browser_download_url: `https://example.invalid/${name}` })),
};

test("versions compare numerically", () => {
  assert.equal(versionOf(release), "0.4.0");
  assert.ok(isNewer("0.10.0", "0.9.2"));
  assert.ok(isNewer("0.3.3", "0.3"));
  assert.ok(!isNewer("0.3.3", "0.3.3"));
  assert.ok(!isNewer("0.3.2", "0.3.10"));
});

test("each install gets its own installer", () => {
  assert.equal(installerFor(release, "nsis")?.name, "Hark-Windows-x64-setup.exe");
  assert.equal(installerFor(release, "msi")?.name, "Hark-Windows-x64.msi");
  assert.equal(installerFor(release, "deb")?.name, "Hark-Linux-amd64.deb");
  assert.equal(installerFor(release, "rpm")?.name, "Hark-Linux-x86_64.rpm");
  assert.equal(installerFor(release, "appimage")?.name, "Hark-Linux-x86_64.AppImage");
  assert.equal(installerFor(release, "other"), undefined);
  assert.equal(installerFor({ ...release, assets: [] }, "deb"), undefined, "not attached yet");
});

test("release notes become headings, items and paragraphs", () => {
  assert.deepEqual(noteBlocks("## What's new\r\n\n- **Faster** imports\n* Two\n\n\n\nOne\nparagraph\n\nEnd").map((b) => [b.kind, b.spans.map((s) => s.text).join("")]), [
    ["heading", "What's new"], ["item", "Faster imports"], ["item", "Two"], ["text", "One paragraph"], ["text", "End"],
  ]);
  assert.deepEqual(noteBlocks(null), []);
  assert.deepEqual(noteBlocks("\n \n"), []);
});

test("inline Markdown becomes styled spans", () => {
  assert.deepEqual(inlineSpans("Press **Ctrl+K** or `⌘K`, see [the site](https://example.invalid/a)."), [
    { text: "Press " }, { text: "Ctrl+K", bold: true }, { text: " or " }, { text: "⌘K", code: true },
    { text: ", see " }, { text: "the site", href: "https://example.invalid/a" }, { text: "." },
  ]);
  assert.deepEqual(inlineSpans("[not a link](javascript:alert(1))"), [{ text: "[not a link](javascript:alert(1))" }]);
});

test("what's new lists published releases between two versions, newest first", () => {
  const rel = (v: string, extra: Partial<Release> = {}): Release => ({ ...release, tag_name: `v${v}`, ...extra });
  const all = [rel("0.6.0"), rel("0.5.1", { prerelease: true }), rel("0.5.0"), rel("0.4.0", { draft: true }), rel("0.10.0"), rel("0.3.3"), rel("0.3.0")];
  assert.deepEqual(releasesBetween(all, "0.3.3", "0.6.0").map(versionOf), ["0.6.0", "0.5.0"]);
  assert.deepEqual(releasesBetween(all, null, "0.5.0").map(versionOf), ["0.5.0", "0.3.3", "0.3.0"]);
});
