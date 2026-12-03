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

// Update check, against a stand-in for GitHub
await page.route("https://api.github.com/**", (route) => route.fulfill({
  contentType: "application/json", headers: { "access-control-allow-origin": "*" },
  body: JSON.stringify({ tag_name: "v9.0.0", html_url: "https://example.invalid/release", body: "## New\n- **Better** things",
    assets: [{ name: "Hark-Linux-amd64.deb", browser_download_url: "https://example.invalid/Hark-Linux-amd64.deb" }] }),
}));
await page.evaluate(() => { globalThis.__harkAppInfo = { version: "0.3.3", install: "deb" }; });
await page.locator("header button[title=Project]").click();
await page.getByText("Check for Updates…").click();
await page.locator(".dialog").waitFor();
const dialogText = await page.locator(".dialog").textContent();
check(dialogText.includes("Hark 9.0.0 is available") && dialogText.includes("You have 0.3.3") && dialogText.includes("• Better things"), "check for updates offers the new version with its notes");
await shot("8-update");
await page.getByRole("button", { name: "Download" }).click();
check((await page.evaluate(() => globalThis.__harkOpened)).at(-1) === "https://example.invalid/Hark-Linux-amd64.deb", "download opens this system's installer");
await page.evaluate(() => { globalThis.__harkAppInfo = { version: "9.0.0", install: "deb" }; });
await page.locator("header button[title=Project]").click();
await page.getByText("Check for Updates…").click();
check((await page.locator(".dialog").textContent()).includes("up to date"), "says when Hark is up to date");
await page.getByRole("button", { name: "OK" }).click();

check(errors.length === 0, `no errors in the console${errors.length ? ": " + errors.join(" | ") : ""}`);
await browser.close();
console.log(failures ? `\n${failures} FAILED` : "\nALL PASSED");
process.exit(failures ? 1 : 0);
