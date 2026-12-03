<script lang="ts">
  import { transcriber } from "$lib/transcriber.svelte";
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";
  import type { Code, CodeGroup, Doc } from "$lib/core";
  import Menu, { type MenuItem } from "./Menu.svelte";
  import { showContextMenu } from "$lib/contextmenu.svelte";
  import { mod } from "$lib/platform";

  const p = $derived(app.project);
  const byName = (a: { name: string }, b: { name: string }) => a.name.localeCompare(b.name);
  const groups = $derived([...p.groups].sort(byName));
  const ungrouped = $derived(p.codes.filter((c) => !c.groupID).sort(byName));
  const counts = $derived.by(() => {
    const m = new Map<string, number>();
    for (const q of p.quotations) {
      for (const id of q.codeIDs) m.set(id, (m.get(id) ?? 0) + 1);
      m.set(q.documentID, (m.get(q.documentID) ?? 0) + 1);
    }
    return m;
  });

  let renaming = $state<string | null>(null);
  let renameText = $state("");

  function startRename(id: string, name: string) { renaming = id; renameText = name; }
  function commitRename(fn: (name: string) => void) {
    const name = renameText.trim();
    renaming = null;
    if (name) app.edit(() => fn(name));
  }
  const focus = (el: HTMLInputElement) => { el.focus(); el.select(); };

  const isPage = (kind: string, id?: string) => app.page.kind === kind && (!id || (app.page as { id?: string }).id === id);

  const groupItems = (code: Code): MenuItem[] => [
    { heading: "Group" },
    { label: "No Group", checked: !code.groupID, action: () => app.edit((p) => core.setGroup(p, code.id, undefined)) },
    ...groups.map((g) => ({ label: g.name, checked: code.groupID === g.id, action: () => app.edit((p) => core.setGroup(p, code.id, g.id)) })),
    { label: "New Group…", action: () => { const g = app.newGroup(); app.edit((p) => core.setGroup(p, code.id, g.id)); } },
  ];

  function docMenu(e: MouseEvent, d: Doc) {
    showContextMenu(e, [
      { label: "Rename", action: () => startRename(d.id, d.name) },
      { separator: true },
      { label: "Delete Document", danger: true, action: () => app.edit((p) => core.deleteDocument(p, d.id)) },
    ]);
  }

  function codeMenu(e: MouseEvent, c: Code) {
    showContextMenu(e, [
      { label: "Rename", action: () => startRename(c.id, c.name) },
      { separator: true },
      ...groupItems(c),
      { separator: true },
      { label: "Delete Code", danger: true, action: () => app.edit((p) => core.deleteCode(p, c.id)) },
    ]);
  }

  function groupMenu(e: MouseEvent, g: CodeGroup) {
    showContextMenu(e, [
      { label: "Rename", action: () => startRename(g.id, g.name) },
      { label: "New Code in Group", action: () => { const c = app.newCode(); app.edit((p) => core.setGroup(p, c.id, g.id)); } },
      { separator: true },
      { label: "Delete Group (Keep Codes)", danger: true, action: () => app.edit((p) => core.deleteGroup(p, g.id)) },
    ]);
  }

  const addItems: MenuItem[] = [
    { label: "New Code", action: () => app.newCode() },
    { label: "New Group", action: () => app.newGroup() },
  ];
</script>

{#snippet nameOrField(id: string, name: string, commit: (n: string) => void)}
  {#if renaming === id}
    <input class="rename" use:focus bind:value={renameText}
           onkeydown={(e) => { if (e.key === "Enter") commitRename(commit); if (e.key === "Escape") renaming = null; }}
           onblur={() => commitRename(commit)} />
  {:else}
    <span class="name">{name}</span>
  {/if}
{/snippet}

{#snippet codeRow(c: Code, indent: boolean)}
  <button class="row" class:indent class:selected={isPage("code", c.id)}
          onclick={() => app.open({ kind: "code", id: c.id })}
          ondblclick={() => startRename(c.id, c.name)} oncontextmenu={(e) => codeMenu(e, c)}>
    <span class="dot" style="background:{core.colorOf(c)}"></span>
    {@render nameOrField(c.id, c.name, (n) => (c.name = n))}
    {#if counts.get(c.id)}<span class="count">{counts.get(c.id)}</span>{/if}
  </button>
{/snippet}

<nav>
  <button class="row" class:selected={isPage("overview")} onclick={() => app.open({ kind: "overview" })}>
    <span class="glyph">▦</span><span class="name">Overview</span>
  </button>

  <div class="header">
    <span>Documents</span>
    <button class="plain add" title="Import recordings and documents" onclick={() => app.importFiles()}>＋</button>
  </div>
  {#each p.documents as d (d.id)}
    <button class="row" class:selected={isPage("document", d.id)} onclick={() => app.open({ kind: "document", id: d.id })}
            ondblclick={() => startRename(d.id, d.name)} oncontextmenu={(e) => docMenu(e, d)}>
      <span class="glyph">{d.kind === "transcript" ? "♪" : "¶"}</span>
      {@render nameOrField(d.id, d.name, (n) => (d.name = n))}
      {#if transcriber.current?.docID === d.id}<span class="count">{transcriber.current.stage === "transcribing" ? `${Math.round(transcriber.current.fraction * 100)}%` : "…"}</span>
      {:else if transcriber.queue.some((j) => j.docID === d.id)}<span class="count" title="Waiting to transcribe">⋯</span>
      {:else if counts.get(d.id)}<span class="count">{counts.get(d.id)}</span>{/if}
    </button>
  {:else}
    <p class="hint">Import recordings, Word, PDF or text files, or drop them on this window.</p>
  {/each}

  <div class="header">
    <span>Codes</span>
    <Menu items={addItems} plain title="New code or group">
      {#snippet label()}<span class="add">＋</span>{/snippet}
    </Menu>
  </div>
  {#each groups as g (g.id)}
    {@const codes = core.codesIn(p, g.id).sort(byName)}
    <button class="row" class:selected={isPage("group", g.id)} onclick={() => app.open({ kind: "group", id: g.id })}
            ondblclick={() => startRename(g.id, g.name)} oncontextmenu={(e) => groupMenu(e, g)}>
      <span class="chevron" role="presentation" class:closed={app.collapsed[g.id]}
            onclick={(e) => { e.stopPropagation(); app.collapsed[g.id] = !app.collapsed[g.id]; }}>▾</span>
      <span class="glyph">▤</span>
      {@render nameOrField(g.id, g.name, (n) => (g.name = n))}
      {#if core.quotationsInGroup(p, g.id).length}<span class="count">{core.quotationsInGroup(p, g.id).length}</span>{/if}
    </button>
    {#if !app.collapsed[g.id]}
      {#each codes as c (c.id)}{@render codeRow(c, true)}{/each}
    {/if}
  {/each}
  {#each ungrouped as c (c.id)}{@render codeRow(c, false)}{/each}
  {#if !p.codes.length}
    <p class="hint">Highlight words in a document and press {mod}K to code them.</p>
  {/if}
</nav>

<style>
  nav { padding: 10px 8px 24px; display: flex; flex-direction: column; gap: 1px; }
  .header { display: flex; align-items: center; justify-content: space-between; padding: 14px 8px 4px; font-size: 12px; font-weight: 650; color: var(--text-2); }
  .add { font-size: 15px; color: var(--text-2); line-height: 1; }
  .row { display: flex; align-items: center; gap: 8px; width: 100%; padding: 4px 8px; border: none; background: none; border-radius: 6px; text-align: left; min-height: 28px; }
  .row:hover { background: var(--bg-hover); }
  .row.selected { background: var(--accent-soft); }
  .row.indent { padding-left: 34px; }
  .glyph { width: 14px; text-align: center; color: var(--text-2); flex: none; }
  .chevron { width: 12px; font-size: 12px; color: var(--text-2); transition: transform .12s; flex: none; }
  .chevron.closed { transform: rotate(-90deg); }
  .name { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .count { font-size: 12px; color: var(--text-3); font-variant-numeric: tabular-nums; }
  .rename { flex: 1; min-width: 0; padding: 1px 4px; }
  .hint { margin: 2px 8px; font-size: 12px; color: var(--text-3); }
</style>
