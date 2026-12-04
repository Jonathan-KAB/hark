<script lang="ts">
  import { onMount } from "svelte";
  import { app } from "$lib/app.svelte";
  import * as os from "$lib/platform";
  import Toolbar from "./Toolbar.svelte";
  import Sidebar from "./Sidebar.svelte";
  import DocumentView from "./DocumentView.svelte";
  import CodePage from "./CodePage.svelte";
  import GroupPage from "./GroupPage.svelte";
  import Overview from "./Overview.svelte";
  import Welcome from "./Welcome.svelte";
  import Inspector from "./Inspector.svelte";
  import CodePicker from "./CodePicker.svelte";
  import StatusBar from "./StatusBar.svelte";
  import ContextMenu from "./ContextMenu.svelte";
  import UpdateDialog from "./UpdateDialog.svelte";
  import SpeechDialog from "./SpeechDialog.svelte";
  import SimilarDialog from "./SimilarDialog.svelte";
  import { player } from "$lib/player.svelte";
  import { transcriber } from "$lib/transcriber.svelte";
  import { updater } from "$lib/updater.svelte";
  import { similar } from "$lib/similar.svelte";

  let dark = $state(false);

  onMount(() => {
    const mq = window.matchMedia("(prefers-color-scheme: dark)");
    const update = () => (dark = mq.matches);
    update();
    mq.addEventListener("change", update);
    os.listen((paths) => app.importFiles(paths), async () => {
      if (transcriber.current || transcriber.queue.length) {
        if (!(await os.ask("Recordings that haven't finished transcribing will need to be transcribed again.", "Stop transcribing and quit?", "Quit", "Keep Transcribing"))) return false;
      }
      return app.confirmDiscard();
    });
    os.setTitle("Untitled Project — Hark");
    smokeTest().then((testing) => { if (!testing) updater.checkOnLaunch(); });
    const timer = setInterval(() => app.autosave(), 30_000);
    return () => { mq.removeEventListener("change", update); clearInterval(timer); };
  });

  /** Run as an automated check: import, code, save, reopen, quit with 0 on success. */
  async function smokeTest(): Promise<boolean> {
    const file = await os.smokeTestFile();
    if (!file) return false;
    try {
      await app.importFiles([file]);
      const seg = app.currentDoc?.segments[1];
      if (!seg) throw new Error("import produced no passages");
      app.applyCode({ name: "Smoke" }, { kind: "selection", segID: seg.id, location: 0, length: 8 });
      app.path = file + ".hark";
      if (!(await app.save())) throw new Error("save failed");
      app.dirty = false;
      await app.openProject(file + ".hark");
      if (app.project.quotations.length !== 1 || app.project.codes[0]?.name !== "Smoke") throw new Error("reopened project is wrong");
      // With the English sentence model in HARK_MODELS_DIR, find passages like the coded one.
      if ((await os.similarModels()).find((m) => m.id === "english")?.downloaded) {
        similar.setModel("english");
        const code = app.project.codes[0];
        await similar.find(code.id);
        const found = similar.results[code.id] ?? [];
        if (!found.length) throw new Error(`similar passages found nothing ${app.notice?.text ?? ""}`);
        await os.smokeLog(`  ✓ similar passages: ${found.length}, closest at ${found[0].distance.toFixed(2)}`);
      }
      const audio = await os.smokeTestAudio();
      if (audio) {
        transcriber.setModel(audio[1]);
        await app.importFiles([audio[0]]);
        const id = app.currentDoc?.id;
        while (transcriber.current || transcriber.queue.length) await new Promise((r) => setTimeout(r, 200));
        const doc = app.project.documents.find((d) => d.id === id);
        const text = doc?.segments.map((s) => s.text).join(" ") ?? "";
        await os.smokeLog(`  ✓ transcribed: ${text}`);
        if (!/colleagues/i.test(text) || !doc?.segments[0].words?.length) throw new Error(`transcription is wrong: "${text}" ${app.notice?.text ?? ""}`);
        if (!(await app.save())) throw new Error("save failed");
      }
      await os.quit(0);
    } catch (e) {
      await os.smokeLog(`  ✗ smoke test failed: ${e instanceof Error ? e.message : e}`);
      await os.quit(1);
    }
    return true;
  }

  const theme = $derived(app.appearance === "system" ? (dark ? "dark" : "light") : app.appearance);
  $effect(() => { document.documentElement.dataset.theme = theme; });

  const empty = $derived(!app.project.documents.length && !app.project.codes.length);
  const showInspector = $derived(app.showInspector && app.page.kind === "document" && !!app.currentDoc);

  function onKey(e: KeyboardEvent) {
    const cmd = e.metaKey || e.ctrlKey;
    const inField = (e.target as HTMLElement).closest("input, textarea, select, [contenteditable]");
    if (e.key === "Escape") { app.picker = null; return; }
    if (!cmd) return;
    const k = e.key.toLowerCase();
    const run = (fn: () => void) => { e.preventDefault(); fn(); };
    if (k === "s") return run(() => app.save(e.shiftKey));
    if (k === "o") return run(() => app.openProject());
    if (k === "n" && !e.altKey) return run(() => app.newProject());
    if (k === "i" && !e.altKey) return run(() => app.importFiles());
    if (k === "i" && e.altKey) return run(() => (app.showInspector = !app.showInspector));
    // Speakers: Ctrl+1–9 label the passage and move on; they work while typing in the inspector too.
    const digit = /^Digit([1-9])$/.exec(e.code);
    if (digit && !e.altKey && !e.shiftKey && app.currentDoc) return run(() => app.labelSpeaker(Number(digit[1])));
    if (e.code === "KeyK" && e.altKey && !inField) return run(() => app.splitHere());
    if (k === "k") return run(() => app.openPicker());
    if (k === "f" && !e.altKey) return run(() => (document.getElementById("search") as HTMLInputElement | null)?.select());
    if (k === "0") return run(() => app.open({ kind: "overview" }));
    if (k === "p") return run(() => player.toggle());
    if (inField) return; // let fields undo their own typing and move their own cursor
    if (k === "z") return run(() => (e.shiftKey ? app.redo() : app.undo()));
    if (k === "y") return run(() => app.redo());
    if (e.key === "ArrowUp" && e.altKey) return run(() => (e.shiftKey ? app.extendSelectionBy(-1) : app.moveSelection(-1)));
    if (e.key === "ArrowDown" && e.altKey) return run(() => (e.shiftKey ? app.extendSelectionBy(1) : app.moveSelection(1)));
    if (e.key === "ArrowLeft" && e.altKey && player.ready) return run(() => player.skip(-5));
    if (e.key === "ArrowRight" && e.altKey && player.ready) return run(() => player.skip(5));
  }
</script>

<svelte:window onkeydown={onKey} />

<div class="shell" class:with-inspector={showInspector}>
  <Toolbar />
  <aside class="sidebar"><Sidebar /></aside>
  <main>
    {#if empty}
      <Welcome />
    {:else if app.page.kind === "document" && app.currentDoc}
      <DocumentView doc={app.currentDoc} />
    {:else if app.page.kind === "code"}
      <CodePage id={app.page.id} />
    {:else if app.page.kind === "group"}
      <GroupPage id={app.page.id} />
    {:else}
      <Overview />
    {/if}
  </main>
  {#if showInspector}
    <aside class="inspector"><Inspector /></aside>
  {/if}
  <StatusBar />
</div>

{#if app.picker}
  <CodePicker />
{/if}
<ContextMenu />
<UpdateDialog />
<SpeechDialog />
<SimilarDialog />

<style>
  :global(:root) {
    --bg: #ffffff; --bg-side: #f4f4f6; --bg-raised: #f6f6f8; --bg-hover: rgba(0,0,0,.05);
    --text: #1d1d1f; --text-2: #6e6e73; --text-3: #a1a1a6; --line: rgba(0,0,0,.1);
    --accent: #5c45f2; --accent-soft: rgba(92,69,242,.12); --danger: #e5352b;
    --shadow: 0 8px 30px rgba(0,0,0,.18); --tint-alpha: .22;
    color-scheme: light;
  }
  :global(:root[data-theme="dark"]) {
    --bg: #1e1e1e; --bg-side: #262628; --bg-raised: #2a2a2c; --bg-hover: rgba(255,255,255,.07);
    --text: #ececee; --text-2: #a1a1a6; --text-3: #6e6e73; --line: rgba(255,255,255,.1);
    --accent: #8b7bff; --accent-soft: rgba(139,123,255,.2); --danger: #ff6159;
    --shadow: 0 8px 30px rgba(0,0,0,.55); --tint-alpha: .3;
    color-scheme: dark;
  }
  :global(*) { box-sizing: border-box; }
  :global(html, body) {
    margin: 0; height: 100%; overflow: hidden; background: var(--bg); color: var(--text);
    font: 14px/1.45 system-ui, -apple-system, "Segoe UI", Ubuntu, Cantarell, "Noto Sans", sans-serif;
    -webkit-font-smoothing: antialiased; user-select: none; cursor: default;
  }
  :global(input, textarea, select, button) { font: inherit; color: inherit; }
  :global(input, textarea) {
    user-select: text; background: var(--bg-raised); border: 1px solid var(--line); border-radius: 6px; padding: 6px 8px;
  }
  :global(input:focus, textarea:focus, select:focus) { outline: 2px solid var(--accent-soft); border-color: var(--accent); }
  :global(textarea) { resize: vertical; width: 100%; }
  :global(select) { background: var(--bg-raised); border: 1px solid var(--line); border-radius: 6px; padding: 4px 6px; }
  :global(button) {
    background: var(--bg-raised); border: 1px solid var(--line); border-radius: 6px; padding: 4px 10px; cursor: default;
  }
  :global(button:hover:not(:disabled)) { background: var(--bg-hover); }
  :global(button:disabled) { opacity: .45; }
  :global(button.plain) { background: none; border: none; padding: 2px 4px; }
  :global(button.primary) { background: var(--accent); border-color: var(--accent); color: white; }
  :global(h1, h2, h3) { margin: 0; font-weight: 650; }
  :global(.secondary) { color: var(--text-2); }
  :global(.tertiary) { color: var(--text-3); }
  :global(.page) { height: 100%; overflow: auto; padding: 28px 32px 48px; }
  :global(.page-inner) { max-width: 860px; margin: 0 auto; display: flex; flex-direction: column; gap: 22px; }
  :global(.section-title) { font-size: 12px; font-weight: 650; color: var(--text-2); text-transform: none; margin-bottom: 6px; }
  :global(.dot) { display: inline-block; width: 8px; height: 8px; border-radius: 50%; flex: none; }
  :global(table) { border-collapse: collapse; width: 100%; }
  :global(th) { text-align: left; font-weight: 600; color: var(--text-2); font-size: 12px; }
  :global(th, td) { padding: 6px 8px; border-bottom: 1px solid var(--line); }
  :global(td.num, th.num) { text-align: right; font-variant-numeric: tabular-nums; }

  .shell {
    display: grid; height: 100vh;
    grid-template: "bar bar" auto "side main" 1fr "status status" auto / 240px 1fr;
  }
  .shell.with-inspector { grid-template: "bar bar bar" auto "side main insp" 1fr "status status status" auto / 240px 1fr 290px; }
  .sidebar { grid-area: side; background: var(--bg-side); border-right: 1px solid var(--line); overflow: auto; }
  main { grid-area: main; min-width: 0; min-height: 0; overflow: hidden; }
  .inspector { grid-area: insp; border-left: 1px solid var(--line); overflow: auto; background: var(--bg-side); }
</style>
