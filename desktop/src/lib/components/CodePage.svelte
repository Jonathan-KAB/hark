<script lang="ts">
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";
  import { PALETTE, PALETTE_NAMES } from "$lib/core";
  import Menu, { type MenuItem } from "./Menu.svelte";
  import QuoteList from "./QuoteList.svelte";
  import { similar } from "$lib/similar.svelte";

  let { id }: { id: string } = $props();
  const p = $derived(app.project);
  const code = $derived(core.findCode(p, id));
  const quotes = $derived(code ? core.quotationsWith(p, code.id) : []);
  const perDoc = $derived(p.documents.map((d) => ({ d, n: quotes.filter((q) => q.documentID === d.id).length })));
  const max = $derived(Math.max(1, ...perDoc.map((x) => x.n)));
  const docsWith = $derived(perDoc.filter((x) => x.n).length);
  const running = $derived(similar.running?.codeID === id ? similar.running : null);
  /** This code's similar passages that still exist and haven't been coded with it since. */
  const found = $derived.by(() => {
    const list = similar.results[id];
    if (!list) return null;
    const coded = new Set(quotes.map((q) => q.segmentID));
    return list.flatMap((r) => {
      const hit = core.findSegment(p, r.segID);
      return hit && !coded.has(r.segID) ? [{ ...r, seg: hit.seg, doc: hit.doc }] : [];
    });
  });

  const colorItems = $derived<MenuItem[]>(PALETTE.map((_, i) => ({
    label: PALETTE_NAMES[i], checked: code?.colorIndex === i, action: () => app.edit(() => { if (code) code.colorIndex = i; }),
  })));
  const mergeItems = $derived<MenuItem[]>(p.codes.filter((c) => c.id !== id).map((c) => ({
    label: c.name, action: () => app.edit((p) => { core.mergeCode(p, id, c.id); app.open({ kind: "code", id: c.id }); }),
  })));
</script>

{#if code}
  <div class="page"><div class="page-inner">
    <div class="title">
      <span class="dot big" style="background:{core.colorOf(code)}"></span>
      <input class="name" value={code.name} aria-label="Code name"
             onchange={(e) => { const v = e.currentTarget.value.trim(); if (v) app.edit(() => (code.name = v)); }} />
    </div>
    <div class="row">
      <span class="secondary">{quotes.length} quotation{quotes.length === 1 ? "" : "s"} · {docsWith} of {p.documents.length} documents</span>
      <span class="spacer"></span>
      <label class="secondary">Group
        <select value={code.groupID ?? ""} onchange={(e) => app.edit((p) => core.setGroup(p, code.id, e.currentTarget.value || undefined))}>
          <option value="">No group</option>
          {#each p.groups as g (g.id)}<option value={g.id}>{g.name}</option>{/each}
        </select>
      </label>
      <Menu items={colorItems} align="right">{#snippet label()}Colour ▾{/snippet}</Menu>
      <button onclick={() => app.exportReport([code.id])} title="Every quotation for this code, with its source, as a Word document">Report (Word)…</button>
      <Menu items={[...mergeItems, { separator: true }, { label: "Delete Code", danger: true, action: () => app.edit((p) => core.deleteCode(p, id)) }]} align="right">
        {#snippet label()}More ▾{/snippet}
      </Menu>
    </div>

    <div>
      <div class="section-title">Definition</div>
      <textarea rows="3" placeholder="What does this code mean, and when should it be applied? A clear definition keeps your coding consistent."
                value={code.definition ?? ""} oninput={(e) => app.type(`def-${id}`, () => (code.definition = e.currentTarget.value))}></textarea>
    </div>

    {#if p.documents.length}
      <div>
        <div class="section-title">Across documents</div>
        <div class="bars">
          {#each perDoc as { d, n } (d.id)}
            <span class="dname">{d.name}</span>
            <span class="track"><span class="fill" style="width:{(n / max) * 100}%; background:{core.colorOf(code)}"></span></span>
            <span class="n">{n}</span>
          {/each}
        </div>
      </div>
    {/if}

    <QuoteList {quotes} accent={() => core.colorOf(code)} />

    <div class="similar">
      <div class="similar-head">
        <div>
          <div class="section-title">Similar passages</div>
          <p class="tertiary hint">Passages that resemble this code's quotations but aren't coded with it yet. Found by meaning, not just matching words. Runs on this computer.</p>
        </div>
        {#if running}
          <progress max="1" value={running.fraction || undefined} aria-label="Finding similar passages"></progress>
        {:else}
          <button disabled={!quotes.length || !!similar.running} onclick={() => similar.find(id)}>{found ? "Search Again" : "Find Similar"}</button>
        {/if}
      </div>
      {#if found}
        {#each found as r (r.segID)}
          <div class="hit">
            <div class="hit-text">
              <div class="clamp">{r.seg.text}</div>
              <div class="tertiary small">{r.doc.name}{r.seg.speaker ? `, ${r.seg.speaker}` : ""}</div>
            </div>
            <div class="hit-actions">
              <button onclick={() => { app.applyCode({ id }, { kind: "passage", segID: r.segID }); similar.drop(id, r.segID); }}>Add to Code</button>
              <button class="plain link" onclick={() => app.revealSegment(r.docID, r.segID)}>Show</button>
            </div>
          </div>
        {:else}
          <p class="secondary">Nothing similar found.</p>
        {/each}
      {/if}
    </div>
  </div></div>
{/if}

<style>
  .title { display: flex; align-items: center; gap: 10px; }
  .big { width: 14px; height: 14px; }
  .name { font-size: 24px; font-weight: 650; border: 1px solid transparent; background: none; padding: 2px 6px; margin-left: -6px; flex: 1; }
  .name:hover { border-color: var(--line); }
  .row { display: flex; align-items: center; gap: 10px; margin-top: -12px; font-size: 13px; }
  .spacer { flex: 1; }
  .bars { display: grid; grid-template-columns: minmax(80px, 200px) 1fr 30px; gap: 4px 10px; align-items: center; font-size: 13px; padding: 10px 12px; background: var(--bg-raised); border-radius: 8px; }
  .dname { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .track { height: 8px; border-radius: 4px; background: var(--bg-hover); overflow: hidden; }
  .fill { display: block; height: 100%; border-radius: 4px; }
  .similar { display: flex; flex-direction: column; gap: 8px; border-top: 1px solid var(--line); padding-top: 16px; }
  .similar-head { display: flex; align-items: flex-start; gap: 16px; justify-content: space-between; }
  .similar-head button { white-space: nowrap; }
  .similar-head progress { width: 120px; margin-top: 4px; accent-color: var(--accent); }
  .hint { margin: 0; font-size: 12.5px; }
  .hit { display: flex; gap: 12px; padding: 10px 12px; border-radius: 8px; background: var(--bg-raised); }
  .hit-text { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 4px; font-size: 14px; }
  .clamp { display: -webkit-box; -webkit-line-clamp: 4; line-clamp: 4; -webkit-box-orient: vertical; overflow: hidden; user-select: text; }
  .small { font-size: 12px; }
  .hit-actions { display: flex; flex-direction: column; align-items: flex-end; gap: 4px; }
  .link { color: var(--accent); font-size: 12px; }
  .n { text-align: right; font-variant-numeric: tabular-nums; color: var(--text-2); }
</style>
