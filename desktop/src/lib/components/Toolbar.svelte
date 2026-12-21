<script lang="ts">
  import { app, type Appearance } from "$lib/app.svelte";
  import { isMac, mod } from "$lib/platform";
  import Menu, { type MenuItem } from "./Menu.svelte";
  import { updater } from "$lib/updater.svelte";
  import { transcriber } from "$lib/transcriber.svelte";
  import { similar } from "$lib/similar.svelte";

  const hasDocs = $derived(app.project.documents.length > 0);
  const canCode = $derived(!!(app.selection?.length || app.selectedSegID));

  const look = (a: Appearance, label: string): MenuItem =>
    ({ label, checked: app.appearance === a, action: () => app.setAppearance(a) });

  const fileItems = $derived<MenuItem[]>([
    { label: "New Project", shortcut: `${mod}N`, action: () => app.newProject() },
    { label: "Open Project…", shortcut: `${mod}O`, action: () => app.openProject() },
    { separator: true },
    { label: "Save", shortcut: `${mod}S`, action: () => app.save(), disabled: !hasDocs },
    { label: "Save As…", shortcut: isMac ? "⇧⌘S" : "Ctrl+Shift+S", action: () => app.save(true), disabled: !hasDocs },
    { separator: true },
    { label: "Speech Model…", action: () => transcriber.openSettings() },
    { label: "Similar Passages Model…", action: () => similar.openSettings() },
    { separator: true },
    { heading: "Appearance" },
    look("system", "Match System"), look("light", "Light"), look("dark", "Dark"),
    { separator: true },
    { heading: updater.version ? `Hark ${updater.version}` : "Hark" },
    { label: "Check for Updates…", action: () => updater.check(true), disabled: updater.busy },
    { label: "What's New…", action: () => updater.showReleaseNotes(), disabled: updater.busy },
    { label: "Check Automatically", checked: updater.auto, action: () => updater.setAuto(!updater.auto) },
  ]);

  const exportItems = $derived<MenuItem[]>([
    { label: "All Codes Report (Word)…", action: () => app.exportReport(app.project.codes.map((c) => c.id)), disabled: !app.project.codes.length },
    { separator: true },
    { label: "Quotations (CSV)…", action: () => app.exportCSV("quotations"), disabled: !app.project.quotations.length },
    { label: "Codebook (CSV)…", action: () => app.exportCSV("codebook"), disabled: !app.project.codes.length },
  ]);
</script>

<header>
  <Menu items={fileItems} title="Project" plain>
    {#snippet label()}<span class="icon">☰</span>{/snippet}
  </Menu>
  <div class="title">
    <strong>{app.title}</strong>
    <span class="tertiary">{app.dirty ? (app.path ? "Edited" : "Not saved") : app.path ? "Saved" : ""}</span>
  </div>
  <div class="spacer"></div>
  {#if hasDocs}
    <input id="search" class="search" type="search" placeholder="Search" bind:value={app.searchText}
           title="Find passages in this document; code every matching sentence ({mod}F)"
           onkeydown={(e) => { if (e.key === "Escape") { app.searchText = ""; e.currentTarget.blur(); } }} />
  {/if}
  <button onclick={() => app.importFiles()} title="Import recordings, Word, PDF or text files ({mod}I)">＋ Import</button>
  <button onclick={() => app.openPicker()} disabled={!canCode} title="Code the selected words ({mod}K)">Code</button>
  <Menu items={exportItems} align="right" title="Export">
    {#snippet label()}Export ▾{/snippet}
  </Menu>
  {#if app.page.kind === "document"}
    <button class:on={app.showInspector} onclick={() => (app.showInspector = !app.showInspector)} title="Show or hide the inspector">Inspector</button>
  {/if}
</header>

<style>
  header {
    grid-area: bar; display: flex; align-items: center; gap: 8px; padding: 8px 12px;
    border-bottom: 1px solid var(--line); background: var(--bg-side);
  }
  .icon { font-size: 16px; padding: 0 4px; }
  .title { display: flex; flex-direction: column; line-height: 1.2; margin-left: 4px; }
  .title span { font-size: 12px; }
  .spacer { flex: 1; }
  .search { width: 200px; padding: 4px 8px; }
  button.on { background: var(--accent-soft); border-color: var(--accent); }
</style>
