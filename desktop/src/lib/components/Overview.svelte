<script lang="ts">
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";

  const p = $derived(app.project);
  const m = $derived(core.matrix(p));
  const byName = (a: { name: string }, b: { name: string }) => a.name.localeCompare(b.name);
  const sections = $derived([
    ...[...p.groups].sort(byName).map((g) => ({ group: g as core.CodeGroup | null, codes: core.codesIn(p, g.id).sort(byName) })),
    { group: null, codes: p.codes.filter((c) => !c.groupID).sort(byName) },
  ].filter((s) => s.codes.length));
  const cell = (codeID: string, docID: string) => m.get(codeID)?.get(docID) ?? 0;
  const total = (codeID: string) => [...(m.get(codeID)?.values() ?? [])].reduce((a, b) => a + b, 0);
  const groupCell = (g: core.CodeGroup, docID: string) => core.quotationsInGroup(p, g.id).filter((q) => q.documentID === docID).length;
  const words = $derived(p.documents.reduce((n, d) => n + d.segments.reduce((k, s) => k + (s.text.match(/\S+/g)?.length ?? 0), 0), 0));
</script>

<div class="page"><div class="page-inner wide">
  <h1>Overview</h1>
  <div class="stats">
    <div><strong>{p.documents.length}</strong><span>documents</span></div>
    <div><strong>{words.toLocaleString()}</strong><span>words</span></div>
    <div><strong>{p.codes.length}</strong><span>codes</span></div>
    <div><strong>{p.groups.length}</strong><span>groups</span></div>
    <div><strong>{p.quotations.length}</strong><span>quotations</span></div>
  </div>

  <div>
    <div class="section-title">Research question</div>
    <textarea rows="2" placeholder="What are you trying to find out? Keeping it here keeps the coding focused."
              value={p.researchQuestion} oninput={(e) => app.type("rq", () => (p.researchQuestion = e.currentTarget.value))}></textarea>
  </div>

  {#if p.codes.length && p.documents.length}
    <div class="scroll-x">
      <div class="section-title">Codes by document</div>
      <table>
        <thead>
          <tr><th>Code</th>{#each p.documents as d (d.id)}<th class="num doc" title={d.name}>{d.name}</th>{/each}<th class="num">Total</th></tr>
        </thead>
        <tbody>
          {#each sections as s}
            {#if s.group}
              {@const g = s.group}
              <tr class="group" onclick={() => app.open({ kind: "group", id: g.id })}>
                <td>{g.name}</td>
                {#each p.documents as d (d.id)}<td class="num">{groupCell(g, d.id) || ""}</td>{/each}
                <td class="num">{core.quotationsInGroup(p, g.id).length}</td>
              </tr>
            {:else if p.groups.length}
              <tr class="group plain-row"><td colspan={p.documents.length + 2}>Not in a group</td></tr>
            {/if}
            {#each s.codes as c (c.id)}
              <tr class="code" onclick={() => app.open({ kind: "code", id: c.id })}>
                <td class:indent={!!s.group || p.groups.length > 0}><span class="dot" style="background:{core.colorOf(c)}"></span> {c.name}</td>
                {#each p.documents as d (d.id)}
                  {@const n = cell(c.id, d.id)}
                  <td class="num"><span class="heat" style="--a:{Math.min(1, n / 6)}; --c:{core.colorOf(c)}">{n || ""}</span></td>
                {/each}
                <td class="num">{total(c.id)}</td>
              </tr>
            {/each}
          {/each}
        </tbody>
      </table>
    </div>
  {:else}
    <p class="tertiary">Code some passages and this page shows your codebook and how each code spreads across your documents.</p>
  {/if}
</div></div>

<style>
  .wide { max-width: 980px; }
  .stats { display: flex; gap: 10px; flex-wrap: wrap; }
  .stats div { flex: 1; min-width: 110px; padding: 12px 14px; border-radius: 10px; background: var(--bg-raised); border: 1px solid var(--line); display: flex; flex-direction: column; }
  .stats strong { font-size: 22px; font-variant-numeric: tabular-nums; }
  .stats span { font-size: 12px; color: var(--text-2); }
  .scroll-x { overflow-x: auto; }
  th.doc { max-width: 120px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  tr.group td { font-weight: 650; background: var(--bg-raised); }
  tr.group:not(.plain-row):hover td, tr.code:hover td { background: var(--bg-hover); }
  .plain-row td { color: var(--text-2); }
  td.indent { padding-left: 22px; }
  .heat { display: inline-block; min-width: 26px; padding: 1px 6px; border-radius: 5px; background: color-mix(in srgb, var(--c) calc(var(--a) * 40%), transparent); }
</style>
