import { test } from "node:test";
import assert from "node:assert/strict";
import { installerFor, isNewer, plainNotes, versionOf, type Release } from "../src/lib/updates.ts";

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

test("release notes lose their Markdown", () => {
  assert.equal(plainNotes(release.body), "What's new\n\n• Faster imports\n\n• Ctrl+K fix");
  assert.equal(plainNotes(null), "");
});
