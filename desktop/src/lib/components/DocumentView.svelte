<script lang="ts">
  import { tick } from "svelte";
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";
  import type { Doc, Quotation, Segment } from "$lib/core";
  import { mod } from "$lib/platform";
  import { showContextMenu } from "$lib/contextmenu.svelte";

  let { doc }: { doc: Doc } = $props();
  const p = $derived(app.project);
  const speakers = $derived(new Set(doc.segments.map((s) => s.speaker).filter(Boolean)).size);
  const hasCodes = $derived(p.quotations.some((q) => q.documentID === doc.id));

  let scroller = $state<HTMLElement>();
  let chips = $state<{ x: number; y: number } | null>(null);

  // Scroll to a passage when asked (Show in Context, keyboard navigation).
  $effect(() => {
    const id = app.reveal;
    if (!id) return;
    tick().then(() => {
      document.getElementById(`seg-${id}`)?.scrollIntoView({ block: "center", behavior: "smooth" });
      app.reveal = null;
    });
  });

  // The selection, if it lies inside one passage's text, as a UTF-16 range in that passage.
  function readSelection() {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount) { app.selection = null; chips = null; return; }
    const range = sel.getRangeAt(0);
    const el = (n: Node) => (n.nodeType === 1 ? (n as Element) : n.parentElement);
    const a = el(range.startContainer)?.closest<HTMLElement>("[data-text]");
    const b = el(range.endContainer)?.closest<HTMLElement>("[data-text]");
    if (!a || a !== b) { app.selection = null; chips = null; return; }
    const offset = (node: Node, off: number) => {
      const r = document.createRange();
      r.selectNodeContents(a);
      r.setEnd(node, off);
      return r.toString().length;
    };
    let from = offset(range.startContainer, range.startOffset);
    let to = offset(range.endContainer, range.endOffset);
    const text = a.textContent ?? "";
    while (from < to && /\s/.test(text[from])) from++;
    while (to > from && /\s/.test(text[to - 1])) to--;
    if (to <= from) { app.selection = null; chips = null; return; }
    const segID = a.dataset.text!;
    app.selectSegment(segID);
    app.selection = { segID, location: from, length: to - from };
    const rect = range.getBoundingClientRect(), box = scroller!.getBoundingClientRect();
    chips = { x: rect.left - box.left, y: rect.bottom - box.top + scroller!.scrollTop + 6 };
  }

  function clickText(e: MouseEvent, seg: Segment) {
    if (!window.getSelection()?.isCollapsed) return;
    const q = (e.target as HTMLElement).closest<HTMLElement>("[data-quotes]")?.dataset.quotes?.split(",");
    app.selectSegment(seg.id);
    app.selectedQuoteID = q?.[0] ?? null;
  }

  function tint(quotes: Quotation[]) {
    if (!quotes.length) return "";
    const sorted = [...quotes].sort((a, b) => a.length - b.length);
    const color = (q: Quotation) => {
      const c = core.findCode(p, q.codeIDs[0]);
      return c ? core.colorOf(c) : "#888";
    };
    const selected = quotes.some((q) => q.id === app.selectedQuoteID);
    let s = `background: color-mix(in srgb, ${color(sorted[0])} ${selected ? 45 : 24}%, transparent);`;
    if (sorted.length > 1) s += `box-shadow: inset 0 -2px 0 ${color(sorted[1])};`;
    return s;
  }

  function marginCodes(seg: Segment) {
    const seen = new Map<string, { code: core.Code; quote: Quotation }>();
    for (const q of core.quotationsIn(p, seg.id)) {
      for (const id of q.codeIDs) {
        const code = core.findCode(p, id);
        if (code && !seen.has(id)) seen.set(id, { code, quote: q });
      }
    }
    return [...seen.values()];
  }

  function passageMenu(e: MouseEvent, seg: Segment) {
    app.selectSegment(seg.id);
    const recent = app.recentCodes.map((c) => ({ label: c.name, action: () => app.applyCode({ id: c.id }, app.selection ? { kind: "selection" as const, ...app.selection } : { kind: "passage" as const, segID: seg.id }) }));
    showContextMenu(e, [
      { label: app.selection ? "Code Selection…" : "Code Whole Passage…", action: () => app.openPicker() },
      ...(recent.length ? [{ heading: "Recent codes" }, ...recent] : []),
    ]);
  }
</script>

<div class="page" bind:this={scroller} onmouseup={readSelection} onkeyup={readSelection} role="presentation">
  <div class="head">
    <h2>{doc.name}</h2>
    <span class="secondary">{speakers ? `${speakers} speaker${speakers === 1 ? "" : "s"}` : `${doc.segments.length} passages`}</span>
  </div>
  {#if doc.kind === "transcript"}
    <p class="note">This transcript was made on a Mac. Its text and codes can be edited here; playback is coming to this version of Hark.</p>
  {/if}

  <div class="passages" class:with-margin={hasCodes}>
    {#each doc.segments as seg, i (seg.id)}
      {@const quotes = core.quotationsIn(p, seg.id)}
      <div id="seg-{seg.id}" class="passage" class:selected={app.selectedSegID === seg.id}
           role="presentation" onmousedown={() => app.selectSegment(seg.id)} oncontextmenu={(e) => passageMenu(e, seg)}>
        <div class="num">¶ {i + 1}</div>
        <div class="body">
          {#if seg.speaker || seg.page || doc.kind === "transcript"}
            <div class="meta">
              {#if doc.kind === "transcript"}<span class="tertiary">{core.clock(seg.start)}</span>{/if}
              {#if seg.speaker}<span>{seg.speaker}</span>{/if}
              {#if seg.page}<span class="tertiary">p. {seg.page}</span>{/if}
            </div>
          {/if}
          <div class="text" data-text={seg.id} role="presentation" onclick={(e) => clickText(e, seg)}>{#each core.runs(seg.text, quotes) as r}{#if r.quotes.length}<mark data-quotes={r.quotes.map((q) => q.id).join(",")} style={tint(r.quotes)}>{seg.text.slice(r.from, r.to)}</mark>{:else}{seg.text.slice(r.from, r.to)}{/if}{/each}</div>
        </div>
        {#if hasCodes}
          <div class="margin">
            {#each marginCodes(seg) as m (m.code.id)}
              <button class="plain code" onclick={() => { app.selectSegment(seg.id); app.selectedQuoteID = m.quote.id; }}>
                <span class="bar" style="background:{core.colorOf(m.code)}"></span>{m.code.name}
              </button>
            {/each}
          </div>
        {/if}
      </div>
    {/each}
  </div>

  {#if chips && app.selection}
    <div class="chips" style="left:{chips.x}px; top:{chips.y}px" role="toolbar">
      <button class="primary" onmousedown={(e) => e.preventDefault()} onclick={() => app.openPicker()}>Code… <span class="key">{mod}K</span></button>
      {#each app.recentCodes as c (c.id)}
        <button onmousedown={(e) => e.preventDefault()} onclick={() => app.applyCode({ id: c.id }, { kind: "selection", ...app.selection! })}>
          <span class="dot" style="background:{core.colorOf(c)}"></span> {c.name}
        </button>
      {/each}
    </div>
  {/if}
</div>

<style>
  .page { position: relative; }
  .head { display: flex; align-items: baseline; gap: 12px; max-width: 900px; margin: 0 auto 18px; }
  .note { max-width: 900px; margin: -8px auto 16px; font-size: 13px; color: var(--text-2); }
  .passages { max-width: 900px; margin: 0 auto; display: flex; flex-direction: column; gap: 4px; }
  .passage { display: grid; grid-template-columns: 44px 1fr; gap: 10px; padding: 8px 12px 10px 0; border-radius: 8px; border: 1px solid transparent; }
  .with-margin .passage { grid-template-columns: 44px 1fr 150px; }
  .passage.selected { background: var(--accent-soft); border-color: color-mix(in srgb, var(--accent) 45%, transparent); }
  .num { text-align: right; font-size: 12px; color: var(--text-3); padding-top: 2px; }
  .meta { display: flex; gap: 8px; font-size: 12px; font-weight: 650; color: var(--text-2); margin-bottom: 2px; }
  .text { font-size: 15.5px; line-height: 1.6; user-select: text; cursor: text; white-space: pre-wrap; overflow-wrap: anywhere; }
  mark { color: inherit; border-radius: 2px; padding: 1px 0; }
  .margin { display: flex; flex-direction: column; gap: 2px; padding-top: 2px; min-width: 0; }
  .code { display: flex; align-items: center; gap: 6px; font-size: 12.5px; color: var(--text-2); text-align: left; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .bar { width: 3px; height: 14px; border-radius: 2px; flex: none; }
  .chips { position: absolute; z-index: 20; display: flex; flex-wrap: wrap; gap: 6px; max-width: 520px; padding: 6px; background: var(--bg-raised); border: 1px solid var(--line); border-radius: 9px; box-shadow: var(--shadow); }
  .chips button { display: flex; align-items: center; gap: 6px; font-size: 13px; }
  .key { opacity: .75; font-size: 12px; }
</style>
