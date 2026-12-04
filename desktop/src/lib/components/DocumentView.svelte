<script lang="ts">
  import { tick, untrack } from "svelte";
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";
  import type { Doc, Quotation, Segment } from "$lib/core";
  import { isMac, mod } from "$lib/platform";
  import { showContextMenu } from "$lib/contextmenu.svelte";
  import { player } from "$lib/player.svelte";
  import { transcriber, LANGUAGES } from "$lib/transcriber.svelte";
  import PlayerBar from "./PlayerBar.svelte";

  let { doc }: { doc: Doc } = $props();
  const p = $derived(app.project);
  const speakers = $derived(new Set(doc.segments.map((s) => s.speaker).filter(Boolean)).size);
  const hasCodes = $derived(p.quotations.some((q) => q.documentID === doc.id));
  const run = $derived(new Set(app.rangeEndID ? app.selectedSegIDs : []));
  const term = $derived(app.searchText.trim());
  const shown = $derived(app.visibleSegments);
  const matches = $derived(term ? core.searchMatches(p, term).length : 0);
  const numberOf = $derived(new Map(doc.segments.map((s, i) => [s.id, i + 1])));

  let scroller = $state<HTMLElement>();
  let chips = $state<{ x: number; y: number } | null>(null);

  // ── Recording ──────────────────────────────────────────────────────────

  const isTranscript = $derived(doc.kind === "transcript");
  const status = $derived(transcriber.statusOf(doc.id));
  const working = $derived(transcriber.current?.docID === doc.id ? transcriber.current : null);
  const modelName = $derived(transcriber.models.find((m) => m.id === transcriber.model)?.label ?? "");
  const languageName = $derived(LANGUAGES.find(([c]) => c === transcriber.language)?.[1] ?? transcriber.language);

  // Point the player at this document's recording.
  $effect(() => {
    const id = doc.id, path = app.path;
    untrack(() => player.load(core.findDoc(app.project, id), path));
  });
  $effect(() => { if (isTranscript && !doc.segments.length) untrack(() => transcriber.refreshModels()); });

  const timedCache = new Map<string, { text: string; words: core.TimedWord[] }>();
  function timed(seg: Segment) {
    const hit = timedCache.get(seg.id);
    if (hit && hit.text === seg.text) return hit.words;
    const words = core.timedWords(seg);
    timedCache.set(seg.id, { text: seg.text, words });
    return words;
  }

  /** The passage being played, and its current word highlighted (CSS Custom Highlight API). */
  let playingID = $state<string | null>(null);
  $effect(() => {
    const t = player.time, on = player.docID === doc.id && !!player.url && (player.playing || t > 0);
    const seg = on ? core.segmentAt(doc, t) : undefined;
    playingID = seg?.id ?? null;
    const highlights = (globalThis as any).CSS?.highlights as Map<string, unknown> | undefined;
    if (!highlights) return;
    const word = seg ? timed(seg).findLast((w) => w.start <= t + 0.02) : undefined;
    const el = seg && document.querySelector(`[data-text="${seg.id}"]`);
    const range = word && el ? rangeIn(el, word.from, word.to) : null;
    if (range) highlights.set("hark-word", new (globalThis as any).Highlight(range));
    else highlights.delete("hark-word");
  });
  $effect(() => () => (globalThis as any).CSS?.highlights?.delete("hark-word"));

  // Keep the passage being played in view.
  $effect(() => {
    const id = playingID;
    if (id && untrack(() => player.playing)) document.getElementById(`seg-${id}`)?.scrollIntoView({ block: "nearest", behavior: "smooth" });
  });

  /** A DOM range for UTF-16 offsets within a passage's text element. */
  function rangeIn(el: Element, from: number, to: number): Range | null {
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    let offset = 0, started = false, node: Node | null;
    while ((node = walker.nextNode())) {
      const len = node.textContent?.length ?? 0;
      if (!started && from <= offset + len) { range.setStart(node, from - offset); started = true; }
      if (started && to <= offset + len) { range.setEnd(node, to - offset); return range; }
      offset += len;
    }
    return null;
  }

  /** Where in the passage's text a collapsed selection (a click) sits. */
  function clickOffset(el: HTMLElement): number | null {
    const sel = window.getSelection();
    if (!sel?.rangeCount || !el.contains(sel.anchorNode)) return null;
    const r = document.createRange();
    r.selectNodeContents(el);
    r.setEnd(sel.anchorNode!, sel.anchorOffset);
    return r.toString().length;
  }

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
    if (e.shiftKey || !window.getSelection()?.isCollapsed) return;
    const q = (e.target as HTMLElement).closest<HTMLElement>("[data-quotes]")?.dataset.quotes?.split(",");
    app.selectSegment(seg.id);
    app.selectedQuoteID = q?.[0] ?? null;
    const at = clickOffset(e.currentTarget as HTMLElement);
    app.caret = at == null ? null : { segID: seg.id, offset: at };
    // Click a word to play from the moment it was said.
    if (player.docID === doc.id && player.url) {
      const word = at == null ? undefined : timed(seg).find((w) => at >= w.from && at <= w.to);
      if (word) void player.play(word.start);
    }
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

  /** Shift-click selects a run of passages, to label their speaker together. */
  function pressPassage(e: MouseEvent, seg: Segment) {
    if (e.shiftKey && app.selectedSegID && app.selectedSegID !== seg.id) {
      e.preventDefault(); // no text selection
      window.getSelection()?.removeAllRanges();
      app.extendSelection(seg.id);
      return;
    }
    // A right-click inside the run keeps it, for its menu.
    if (e.button === 2 && app.selectedSegIDs.includes(seg.id)) return;
    app.selectSegment(seg.id);
  }

  function passageMenu(e: MouseEvent, seg: Segment) {
    // Right-clicking inside a Shift-click run keeps it, so the speaker goes on all of it.
    const run = app.selectedSegIDs;
    const ids = run.includes(seg.id) ? run : [seg.id];
    if (ids.length === 1) app.selectSegment(seg.id);
    const recent = app.recentCodes.map((c) => ({ label: c.name, action: () => app.applyCode({ id: c.id }, app.selection ? { kind: "selection" as const, ...app.selection } : { kind: "passage" as const, segID: seg.id }) }));
    const names = core.speakersIn(doc);
    const next = names.length < 9 ? core.speakerForKey(doc, names.length + 1) : null;
    const labelled = ids.some((id) => doc.segments.find((s) => s.id === id)?.speaker);
    const current = ids.length === 1 ? seg.speaker ?? "" : null;
    const speakerItems = [
      { heading: ids.length > 1 ? `Speaker for ${ids.length} passages` : "Speaker" },
      ...names.map((n, i) => ({ label: n, checked: n === current, shortcut: i < 9 ? `${mod}${i + 1}` : undefined, action: () => app.setSpeaker(n, ids) })),
      ...(next ? [{ label: `New: ${next}`, shortcut: `${mod}${names.length + 1}`, action: () => app.setSpeaker(next, ids) }] : []),
      ...(labelled ? [{ label: "No Speaker", action: () => app.setSpeaker("", ids) }] : []),
    ];
    if (ids.length > 1) { showContextMenu(e, speakerItems); return; }
    const cut = app.caret?.segID === seg.id ? core.wordStart(seg.text, app.caret.offset) : 0;
    const caretHere = cut > 0 && cut < seg.text.length;
    const playheadHere = player.docID === doc.id && core.splitOffsetAt(seg, player.time) != null;
    showContextMenu(e, [
      { label: app.selection ? "Code Selection…" : "Code Whole Passage…", shortcut: `${mod}K`, action: () => app.openPicker() },
      ...(recent.length ? [{ heading: "Recent codes" }, ...recent] : []),
      { separator: true },
      ...speakerItems,
      { separator: true },
      { label: caretHere ? "Split Where Clicked" : "Split at Playhead", shortcut: `${mod}${isMac ? "⌥" : "Alt+"}K`, disabled: !caretHere && !playheadHere, action: () => app.splitHere() },
    ]);
  }
</script>

<div class="docview">
<div class="page" bind:this={scroller} onmouseup={readSelection} onkeyup={readSelection} role="presentation">
  <div class="head">
    <h2>{doc.name}</h2>
    <span class="secondary">{speakers ? `${speakers} speaker${speakers === 1 ? "" : "s"}` : `${doc.segments.length} passages`}</span>
  </div>
  {#if isTranscript && !doc.segments.length}
    <div class="pending">
      {#if working}
        <div class="row">
          <strong>{status}</strong>
          <span class="spacer"></span>
          {#if working.stage !== "model"}<button onclick={() => transcriber.stop(doc.id)}>Stop</button>{/if}
        </div>
        <progress max="1" value={working.stage === "transcribing" ? working.fraction : undefined}></progress>
        {#if working.preview.length}
          <div class="preview">{#each working.preview.slice(-40) as line}<p>{line}</p>{/each}</div>
          <p class="tertiary small">Word timings are added when it finishes. Stopping keeps what's done.</p>
        {:else}
          <p class="tertiary small">Transcription runs on this computer. Nothing is uploaded.</p>
        {/if}
      {:else if status}
        <div class="row"><strong>{status}</strong><span class="spacer"></span><button onclick={() => transcriber.stop(doc.id)}>Don't Transcribe</button></div>
        <p class="tertiary small">It starts when the recordings before it are done.</p>
      {:else if player.missing}
        <strong>Hark can't find this recording.</strong>
        <p class="secondary small">It was at {doc.mediaPath ?? doc.mediaRelativePath}. Put it next to the project file, then open the project again.</p>
      {:else}
        <strong>Not transcribed yet</strong>
        <p class="secondary small">Transcribe it on this computer{modelName ? ` with the ${modelName} model` : ""}, language: {languageName}.</p>
        <div class="row">
          <button class="primary" onclick={() => app.transcribe(doc.id)}>Transcribe</button>
          <button onclick={() => transcriber.openSettings()}>Speech Model…</button>
        </div>
      {/if}
    </div>
  {/if}

  {#if term}
    <div class="search-banner">
      <span class="secondary">{shown.length} passage{shown.length === 1 ? "" : "s"} here · {matches} matching sentence{matches === 1 ? "" : "s"} across the project</span>
      <span class="spacer"></span>
      <button disabled={!matches} onclick={() => app.beginAutoCode()} title="Apply a code to every sentence containing “{term}” in every document">Code All Matches…</button>
    </div>
  {/if}

  <div class="passages" class:with-margin={hasCodes}>
    {#each shown as seg (seg.id)}
      {@const quotes = core.quotationsIn(p, seg.id)}
      <div id="seg-{seg.id}" class="passage" class:selected={app.selectedSegID === seg.id || run.has(seg.id)} class:playing={playingID === seg.id}
           role="presentation" onmousedown={(e) => pressPassage(e, seg)} oncontextmenu={(e) => passageMenu(e, seg)}>
        <div class="num">¶ {numberOf.get(seg.id)}</div>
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
    {:else}
      {#if term && doc.segments.length}<p class="secondary no-match">No passages match “{term}” in this document.</p>{/if}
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
{#if isTranscript && (player.url || (player.missing && doc.segments.length)) && player.docID === doc.id}
  <PlayerBar />
{/if}
</div>

<style>
  .docview { display: flex; flex-direction: column; height: 100%; }
  .docview > .page { flex: 1; min-height: 0; height: auto; }
  .pending { max-width: 900px; margin: 0 auto 16px; padding: 16px 18px; border: 1px solid var(--line); border-radius: 10px; background: var(--bg-raised); display: flex; flex-direction: column; gap: 8px; }
  .pending .row { display: flex; align-items: center; gap: 8px; }
  .pending .spacer { flex: 1; }
  .pending progress { width: 100%; accent-color: var(--accent); }
  .preview { max-height: 50vh; overflow: auto; font-size: 14.5px; line-height: 1.55; color: var(--text-2); }
  .preview p { margin: 0 0 6px; }
  .small { font-size: 12.5px; margin: 0; }
  .passage.playing:not(.selected) { background: var(--bg-hover); }
  :global(::highlight(hark-word)) { background-color: rgba(255, 196, 0, .5); }
  .page { position: relative; }
  .search-banner { display: flex; align-items: center; gap: 10px; max-width: 900px; margin: -6px auto 14px; padding: 7px 12px; border-radius: 8px; background: var(--bg-raised); border: 1px solid var(--line); font-size: 13px; }
  .search-banner .spacer { flex: 1; }
  .no-match { padding-left: 54px; font-size: 13px; }
  .head { display: flex; align-items: baseline; gap: 12px; max-width: 900px; margin: 0 auto 18px; }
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
