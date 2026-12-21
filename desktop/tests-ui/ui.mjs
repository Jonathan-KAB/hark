// Drives the real interface in a browser (the in-browser stand-in replaces Tauri's file
// access and dialogs). Run: node tests-ui/ui.mjs [chrome|webkit] [screenshot-dir]
// Engines: chromium (what Windows' WebView2 is built on), webkit (Linux's WebKitGTK,
// macOS's WKWebView), or chrome (the installed Google Chrome). Expects the dev server on :1420.
import { chromium, webkit } from "playwright";

const engine = process.argv[2] ?? "chromium";
const shots = process.argv[3];
const browser = engine === "webkit"
  ? await webkit.launch({ executablePath: process.env.WEBKIT_PATH })
  : await chromium.launch(engine === "chrome" ? { channel: "chrome" } : {});
const page = await browser.newPage({ viewport: { width: 1280, height: 800 }, deviceScaleFactor: 1 });
const errors = [];
page.on("pageerror", (e) => errors.push(e.message));
page.on("console", (m) => { if (m.type() === "error") errors.push(m.text()); });

let failures = 0;
const check = (ok, msg) => { console.log(ok ? `  ✓ ${msg}` : `  ✗ FAIL: ${msg}`); if (!ok) failures++; };
const mod = engine === "webkit" ? "Meta" : "Control";
const shot = async (name) => { if (shots) await page.screenshot({ path: `${shots}/${engine}-${name}.png` }); };

const TRANSCRIPT = `Interviewer: Can you tell me about your first year on the job?

Participant 1: Honestly it was overwhelming. Nobody explained how the scheduling system worked, so I relied on my colleagues a lot.

Interviewer: How did management support you?

Participant 1: They didn't, really. I don't trust management to follow through on anything they promise.`;

/** Highlights `words` inside passage n (1-based) the way a mouse drag would, then releases. */
async function highlight(n, words) {
  await page.evaluate(([n, words]) => {
    const el = document.querySelectorAll("[data-text]")[n - 1];
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    let node, offset = 0, start, end;
    const at = el.textContent.indexOf(words);
    while ((node = walker.nextNode())) {
      const len = node.textContent.length;
      if (!start && at < offset + len) start = [node, at - offset];
      if (at + words.length <= offset + len) { end = [node, at + words.length - offset]; break; }
      offset += len;
    }
    const r = document.createRange();
    r.setStart(...start); r.setEnd(...end);
    getSelection().removeAllRanges(); getSelection().addRange(r);
    el.dispatchEvent(new MouseEvent("mouseup", { bubbles: true }));
  }, [n, words]);
}

await page.goto("http://127.0.0.1:1420/");
await page.emulateMedia({ colorScheme: "light" });
console.log(`UI (${engine})`);
await page.getByText("Start a project").waitFor({ timeout: 5000 }).catch(() => {});
check(await page.getByText("Start a project").isVisible(), "welcome screen");
await shot("1-welcome");

// Import
await page.evaluate((t) => { globalThis.__harkDisk.set("/data/interview.txt", t); globalThis.__harkDialog.push(["/data/interview.txt"]); }, TRANSCRIPT);
await page.getByRole("button", { name: /Import/ }).first().click();
await page.waitForSelector("[data-text]");
check(await page.locator(".passage").count() === 4, "import makes four passages");
check((await page.locator(".meta").nth(1).textContent()).includes("Participant 1"), "speakers are recognised");

// Code a selection with the keyboard
await highlight(2, "overwhelming");
check(await page.locator(".chips").isVisible(), "highlighting shows the code buttons");
await page.keyboard.press(`${mod}+k`);
await page.getByPlaceholder(/Name a code/).fill("Overwhelmed");
await page.keyboard.press("Enter");
check((await page.locator("mark").first().textContent()) === "overwhelming", "coded words are tinted");
check(await page.locator("nav").getByText("Overwhelmed").isVisible(), "new code appears in the sidebar");

// Second code, then reuse the first from the recent chips
await highlight(4, "trust management");
await page.keyboard.press(`${mod}+k`);
await page.getByPlaceholder(/Find or create/).fill("Distrust");
await page.keyboard.press("Enter");
await highlight(2, "relied on my colleagues");
await page.locator(".chips button", { hasText: "Overwhelmed" }).click();
check(await page.locator("mark").count() === 3, "recent-code chip codes in one click");
await shot("2-document");

// Edit the text in the inspector: the quotation stays on its words
await page.locator(".passage").nth(1).locator(".num").click();
const textArea = page.locator(".insp textarea").first();
await textArea.fill("Well, honestly it was overwhelming. Nobody explained how the scheduling system worked, so I relied on my colleagues a lot.");
await textArea.blur();
check((await page.locator(".passage").nth(1).locator("mark").first().textContent()) === "overwhelming", "editing keeps quotations on their words");

// Undo with the keyboard (outside a field)
await page.locator(".head h2").click();
await page.keyboard.press(`${mod}+z`);
check((await page.locator("[data-text]").nth(1).textContent()).startsWith("Honestly"), "undo restores the edit");

// Group the codes
await page.locator(".header").filter({ hasText: "Codes" }).getByRole("button").click();
await page.getByRole("menuitem", { name: "New Group" }).click();
await page.locator("input.name").fill("Emotions");
await page.locator("input.name").press("Enter");
await page.locator("nav").getByText("Overwhelmed").click();
await page.locator("label", { hasText: "Group" }).locator("select").selectOption({ label: "Emotions" });
check(await page.locator(".bars").isVisible() && (await page.locator(".quote").count()) === 2, "code page lists its quotations");
await shot("3-code");
check(await page.locator(".row.indent", { hasText: "Overwhelmed" }).isVisible(), "code moves under its group in the sidebar");

// Overview
await page.locator("nav").getByText("Overview").click();
check((await page.locator("tr.group").first().textContent()).includes("Emotions"), "overview groups the matrix");
await shot("4-overview");

// Show in Context from a code page
await page.locator("nav").getByText("Distrust").click();
await page.getByText("Show in Context").first().click();
check(await page.locator(".passage.selected").count() === 1 && (await page.locator(".passage.selected").textContent()).includes("trust management"), "show in context selects the passage");

// Save, then reopen from disk
await page.evaluate(() => globalThis.__harkDialog.push("/data/Study.hark"));
await page.keyboard.press(`${mod}+s`);
await page.waitForFunction(() => globalThis.__harkDisk.has("/data/Study.hark"));
const saved = JSON.parse(await page.evaluate(() => globalThis.__harkDisk.get("/data/Study.hark")));
check(saved.codes.length === 2 && saved.groups[0].name === "Emotions" && saved.quotations.length === 3, "project saves codes, groups and quotations");
check(saved.quotations.every((q) => /T\d\d:\d\d:\d\dZ$/.test(q.created)), "dates are written so the Mac app can read them");
check((await page.locator("header").textContent()).includes("Study"), "title shows the project name");
await page.evaluate(() => { globalThis.__harkDialog.push("/data/Study.hark"); });
await page.keyboard.press(`${mod}+o`);
await page.waitForTimeout(200);
check(await page.locator(".passage").count() === 4 && await page.locator("mark").count() === 3, "reopening restores the project");

// Search, then code every matching sentence
await page.keyboard.press(`${mod}+f`);
await page.keyboard.type("colleagues");
check(await page.locator(".passage").count() === 1, "search shows only the matching passages");
check((await page.locator(".search-banner").textContent()).includes("1 matching sentence across the project"), "the banner counts matching sentences");
await page.getByRole("button", { name: "Code All Matches…" }).click();
check((await page.locator(".picker .subject").textContent()).includes("Every sentence containing “colleagues”"), "the picker says what will be coded");
await page.keyboard.type("Peer support");
await page.keyboard.press("Enter");
check((await page.locator(".passage mark", { hasText: "Nobody explained" }).count()) === 1, "the whole sentence is coded");
check((await page.locator("footer, .status, [role=status]").first().textContent() ?? "").includes("Coded 1 sentence"), "says how many sentences were coded");
await page.locator("#search").press("Escape");
check(await page.locator(".passage").count() === 4, "Escape clears the search");

// Word report from the Export menu
await page.evaluate(() => globalThis.__harkDialog.push("/data/Study – Codes.docx"));
await page.getByRole("button", { name: /Export/ }).click();
await page.getByRole("menuitem", { name: "All Codes Report (Word)…" }).click();
await page.waitForFunction(() => globalThis.__harkBytes.has("/data/Study – Codes.docx"));
const report = await page.evaluate(() => {
  const b = globalThis.__harkBytes.get("/data/Study – Codes.docx");
  return { zip: b[0] === 0x50 && b[1] === 0x4b, text: new TextDecoder().decode(b) };
});
check(report.zip && report.text.includes("EMOTIONS") && report.text.includes("Peer support") && report.text.includes("— interview, Participant 1"),
  "the Word report has each group, code and quotation with its source");

// Similar passages (the stand-in compares shared words; the app compares meaning)
await page.locator("nav").getByText("Distrust").click();
await page.getByRole("button", { name: "Find Similar" }).click();
const simDialog = page.locator(".dialog[aria-label='Similar passages model']");
await simDialog.waitFor();
check((await simDialog.textContent()).includes("Download 91 MB and Search"), "the first search asks for a model (English when transcribing in English)");
await shot("12-similar-model");
await simDialog.getByRole("button", { name: /Download 91 MB/ }).click();
await page.locator(".hit").first().waitFor();
check((await page.locator(".hit").first().textContent()).includes("How did management support you?"), "the closest passage comes first");
check(!(await page.locator(".similar").textContent()).includes("trust management to follow"), "passages already coded aren't suggested");
await shot("13-similar");
const before = await page.locator(".quote").count();
await page.locator(".hit").first().getByRole("button", { name: "Add to Code" }).click();
check(await page.locator(".quote").count() === before + 1 && !(await page.locator(".similar").textContent()).includes("How did management"),
  "Add to Code codes the passage and takes it off the list");
await page.locator(".hit").first().getByRole("button", { name: "Show" }).click();
check(await page.locator(".passage.selected").count() === 1, "Show opens the passage in its document");

// Picker and dark mode
await highlight(1, "first year");
await page.keyboard.press(`${mod}+k`);
await shot("5-picker");
await page.keyboard.press("Escape");
await page.emulateMedia({ colorScheme: "dark" });
await page.waitForTimeout(100);
check(await page.evaluate(() => document.documentElement.dataset.theme) === "dark", "follows the system's dark mode");
await shot("6-dark");
await page.locator("nav").getByText("Overview").click();
await shot("7-dark-overview");

// Transcription and playback (the stand-in plays the part of Whisper)
await page.evaluate(() => {
  const words = (text, start, step) => text.split(" ").map((w, i) => ({ w, s: start + i * step, e: start + (i + 1) * step }));
  const one = "Honestly, it was overwhelming.", two = "Nobody explained how the scheduling system worked.";
  globalThis.__harkSpeech.transcripts["/data/Study/Interview 2.m4a"] = [
    { kind: "stage", stage: "transcribing" },
    { kind: "progress", fraction: 0.5 },
    { kind: "preview", start: 0, text: one },
    { kind: "progress", fraction: 1 },
    { kind: "passage", passage: { start: 0, end: 2.5, text: one, words: words(one, 0, 0.6) } },
    { kind: "passage", passage: { start: 2.5, end: 6, text: two, words: words(two, 2.5, 0.5) } },
  ];
  // Eight seconds of a quiet tone, as a WAV the browser can play.
  const rate = 8000, n = rate * 8, buf = new ArrayBuffer(44 + n * 2), v = new DataView(buf);
  const str = (o, s) => [...s].forEach((c, i) => v.setUint8(o + i, c.charCodeAt(0)));
  str(0, "RIFF"); v.setUint32(4, 36 + n * 2, true); str(8, "WAVEfmt "); v.setUint32(16, 16, true);
  v.setUint16(20, 1, true); v.setUint16(22, 1, true); v.setUint32(24, rate, true); v.setUint32(28, rate * 2, true);
  v.setUint16(32, 2, true); v.setUint16(34, 16, true); str(36, "data"); v.setUint32(40, n * 2, true);
  for (let i = 0; i < n; i++) v.setInt16(44 + i * 2, Math.sin(i / 10) * 800, true);
  globalThis.__harkMedia = { "/data/Study/Interview 2.m4a": URL.createObjectURL(new Blob([buf], { type: "audio/wav" })) };
  globalThis.__harkDialog.push(["/data/Study/Interview 2.m4a"]);
});
await page.keyboard.press(`${mod}+i`);
const speech = page.locator(".dialog[aria-label='Speech model']");
await speech.waitFor();
check((await speech.textContent()).includes("Download 488 MB and Transcribe"), "first transcription asks for a speech model (Balanced by default)");
await shot("9-speech-model");
await speech.getByText("Quick").click();
await speech.getByRole("button", { name: "Download 148 MB and Transcribe" }).click();
await page.waitForFunction(() => document.querySelectorAll(".passage").length === 2, null, { timeout: 5000 });
check((await page.locator(".passage").nth(1).textContent()).includes("scheduling system"), "the recording is transcribed into passages");
check((await page.locator("aside.sidebar").textContent()).includes("Interview 2"), "the transcript is listed with the documents");
check(await page.locator("[aria-label=Playback]").count() === 1, "the player appears under the transcript");
await shot("10-transcript");

const box = await page.evaluate(() => {
  const el = document.querySelectorAll("[data-text]")[1];
  const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  let node; while ((node = w.nextNode()) && !node.textContent.includes("scheduling"));
  const at = node.textContent.indexOf("scheduling");
  const r = document.createRange(); r.setStart(node, at + 2); r.setEnd(node, at + 3);
  const b = r.getBoundingClientRect(); return { x: b.x + b.width / 2, y: b.y + b.height / 2 };
});
await page.mouse.click(box.x, box.y);
await page.waitForTimeout(150);
const t = await page.evaluate(() => globalThis.__harkPlayer.time);
check(t >= 4.5 && t < 5.2, `clicking a word plays from when it was said (${t.toFixed(2)}s)`);
check(await page.locator(".passage.playing").count() === 1 && (await page.locator(".passage.playing").textContent()).includes("scheduling"), "the passage being played is marked");
check(await page.evaluate(() => !globalThis.CSS?.highlights || globalThis.CSS.highlights.has("hark-word")), "the word being spoken is highlighted");
await page.keyboard.press(`${mod}+p`);
await page.waitForTimeout(100);
if (await page.evaluate(() => globalThis.__harkPlayer.playing)) { await page.keyboard.press(`${mod}+p`); await page.waitForTimeout(100); }
check(!(await page.evaluate(() => globalThis.__harkPlayer.playing)), `${mod}+P plays and pauses`);
await page.keyboard.press(`${mod}+s`);
await page.waitForTimeout(150);
const withTranscript = JSON.parse(await page.evaluate(() => globalThis.__harkDisk.get("/data/Study.hark")));
const tdoc = withTranscript.documents.find((d) => d.name === "Interview 2");
check(tdoc?.kind === "transcript" && tdoc.segments[1].words.length === 7 && tdoc.mediaRelativePath === "Study/Interview 2.m4a",
  "the transcript saves with word times and a recording path relative to the project");

// Label who's speaking by hand: number keys, Shift-click runs, and split-then-label
const metaOf = async (n) => (await page.locator(".passage").nth(n).locator(".meta").textContent()) ?? "";
await page.locator(".passage").nth(0).locator(".num").click();
await page.keyboard.press(`${mod}+1`);
check((await metaOf(0)).includes("Speaker 1"), `${mod}+1 labels the passage Speaker 1`);
check((await page.locator(".passage.selected").textContent()).includes("scheduling"), "…and moves on to the next passage");
await page.keyboard.press(`${mod}+3`);
check(!(await metaOf(1)).includes("Speaker"), "a skipped number doesn't label");
await page.keyboard.press(`${mod}+2`);
check((await metaOf(1)).includes("Speaker 2"), `${mod}+2 adds Speaker 2`);
await page.locator(".passage").nth(0).locator(".num").click();
await page.locator(".passage").nth(1).locator(".num").click({ modifiers: ["Shift"] });
check(await page.locator(".passage.selected").count() === 2 && (await page.locator(".insp").textContent()).includes("2 passages selected"),
  "Shift-click selects a run of passages");
await shot("11-speakers");
await page.locator(".insp .speaker", { hasText: "Speaker 2" }).click();
check((await metaOf(0)).includes("Speaker 2") && (await metaOf(1)).includes("Speaker 2"), "a speaker button labels the whole run");
await page.locator(".head h2").click();
await page.keyboard.press(`${mod}+z`);
check((await metaOf(0)).includes("Speaker 1") && (await metaOf(1)).includes("Speaker 2"), "labelling a run is one undo step");
// Click mid-word in "scheduling", split there, then label the new half.
await page.mouse.click(box.x, box.y);
await page.keyboard.press(`${mod}+p`); // the click played; pause
await page.keyboard.press(`${mod}+Alt+k`);
check(await page.locator(".passage").count() === 3 && (await page.locator("[data-text]").nth(2).textContent()).startsWith("scheduling system"),
  "split lands at the start of the clicked word");
check((await page.locator(".passage.selected").textContent()).includes("scheduling system"), "the new half is selected, ready to label");
await page.locator(".passage").nth(2).click({ button: "right" });
await page.getByRole("menuitem", { name: /New: Speaker 3/ }).click();
check((await metaOf(2)).includes("Speaker 3"), "the passage menu adds a speaker");

// Update check, against a stand-in for GitHub
const latest = { tag_name: "v9.0.0", html_url: "https://example.invalid/release", body: "## New\n- **Better** things", published_at: "2026-12-20T10:00:00Z",
  assets: [{ name: "Hark-Linux-amd64.deb", browser_download_url: "https://example.invalid/Hark-Linux-amd64.deb" }] };
const releases = [latest,
  { tag_name: "v8.0.0", html_url: "https://example.invalid/8", body: "- Eight's `change`", published_at: "2026-12-10T10:00:00Z", assets: [] },
  { tag_name: "v0.3.3", html_url: "https://example.invalid/0.3.3", body: "- Old news", published_at: "2026-12-03T10:00:00Z", assets: [] }];
await page.route("https://api.github.com/**", (route) => route.fulfill({
  contentType: "application/json", headers: { "access-control-allow-origin": "*" },
  body: JSON.stringify(route.request().url().includes("/releases/latest") ? latest : releases),
}));
await page.evaluate(() => { globalThis.__harkAppInfo = { version: "0.3.3", install: "deb" }; });
await page.locator("header button[title=Project]").click();
await page.getByText("Check for Updates…").click();
await page.locator(".dialog").waitFor();
const dialogText = await page.locator(".dialog").textContent();
check(dialogText.includes("Hark 9.0.0 is available") && dialogText.includes("You have 0.3.3") && dialogText.includes("Better things"), "check for updates offers the new version with its notes");
check(dialogText.includes("2 releases since") && dialogText.includes("Eight's change") && !dialogText.includes("Old news"), "the offer lists every release since the running one");
check(await page.locator(".dialog li strong", { hasText: "Better" }).count() === 1, "release notes keep their formatting");
await shot("8-update");
await page.getByRole("button", { name: "Download" }).click();
check((await page.evaluate(() => globalThis.__harkOpened)).at(-1) === "https://example.invalid/Hark-Linux-amd64.deb", "download opens this system's installer");
await page.evaluate(() => { globalThis.__harkAppInfo = { version: "9.0.0", install: "deb" }; });
await page.locator("header button[title=Project]").click();
await page.getByText("Check for Updates…").click();
check((await page.locator(".dialog").textContent()).includes("up to date"), "says when Hark is up to date");
await page.getByRole("button", { name: "OK" }).click();

// What's New, from the menu and after an update
await page.evaluate(() => { globalThis.__harkAppInfo = { version: "8.0.0", install: "deb" }; });
await page.locator("header button[title=Project]").click();
await page.getByText("What's New…").click();
await page.locator(".dialog").waitFor();
let notes = await page.locator(".dialog").textContent();
check(notes.includes("What's New in Hark") && notes.includes("Hark 8.0.0") && notes.includes("Old news") && !notes.includes("Hark 9.0.0"), "what's new shows releases up to the running one");
await page.getByRole("button", { name: "OK" }).click();
await page.evaluate(async () => {
  localStorage.setItem("lastRunVersion", "0.3.3");
  globalThis.__harkCheckUpdates = true;
  await globalThis.__harkUpdater.checkOnLaunch();
  await new Promise((r) => setTimeout(r, 300));
  globalThis.__harkCheckUpdates = false;
});
await page.locator(".dialog").waitFor();
notes = await page.locator(".dialog").textContent();
check(notes.includes("Hark has been updated to 8.0.0") && notes.includes("Eight's change") && !notes.includes("Old news"), "after an update, shows what changed since the last version");
await shot("10-whats-new");
await page.getByRole("button", { name: "OK" }).click();
check(await page.evaluate(() => localStorage.getItem("lastRunVersion")) === "8.0.0", "remembers the version that ran");

check(errors.length === 0, `no errors in the console${errors.length ? ": " + errors.join(" | ") : ""}`);
await browser.close();
console.log(failures ? `\n${failures} FAILED` : "\nALL PASSED");
process.exit(failures ? 1 : 0);
