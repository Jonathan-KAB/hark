<script lang="ts">
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";
  import { isMac, mod } from "$lib/platform";
  import { player } from "$lib/player.svelte";

  const p = $derived(app.project);
  const found = $derived(app.selectedSegment);
  const seg = $derived(found?.seg);
  const quotes = $derived(seg ? core.quotationsIn(p, seg.id).sort((a, b) => a.location - b.location) : []);
  const isLast = $derived(found ? found.index + 1 >= found.doc.segments.length : true);
  const ids = $derived(app.selectedSegIDs);
  const doc = $derived(app.currentDoc);
  const speakers = $derived(doc ? core.speakersIn(doc) : []);
  /** The selected passages' speaker if they share one, otherwise "". */
  const common = $derived.by(() => {
    const names = new Set(doc?.segments.filter((s) => ids.includes(s.id)).map((s) => s.speaker ?? ""));
    return names.size === 1 ? [...names][0] : "";
  });

  let textArea = $state<HTMLTextAreaElement>();
  let draft = $state("");
  let speakerDraft = $state("");
  // Keep the drafts in step with the selected passage.
  $effect(() => { draft = seg?.text ?? ""; });
  $effect(() => { speakerDraft = common; });

  function commitText() {
    if (seg && draft !== seg.text) app.edit((p) => core.setText(p, seg.id, draft));
  }

  function commitSpeaker(everywhere: boolean) {
    if (!doc || !ids.length) return;
    const old = common, next = speakerDraft.trim();
    if (next === old) return;
    if (everywhere && old && next) app.edit((p) => core.renameSpeaker(p, doc.id, old, next));
    else app.setSpeaker(next, ids);
  }

  function split() {
    if (!seg || !textArea) return;
    commitText();
    const at = textArea.selectionStart;
    app.edit((p) => {
      const tail = core.splitSegment(p, seg.id, at);
      if (tail) app.selectSegment(tail.id);
    });
  }
</script>

{#snippet speakerSection()}
  <section>
    <div class="section-title">Speaker</div>
    <input bind:value={speakerDraft} placeholder={ids.length > 1 && !common ? "Several speakers" : "No speaker"}
           onkeydown={(e) => { if (e.key === "Enter") commitSpeaker(false); }} onblur={() => commitSpeaker(false)} />
    {#if common && speakerDraft.trim() && speakerDraft.trim() !== common}
      <button class="wide" onmousedown={(e) => e.preventDefault()} onclick={() => commitSpeaker(true)}>
        Rename “{common}” everywhere in this document
      </button>
    {/if}
    {#each speakers as name, i (name)}
      <button class="speaker" class:current={name === common} onclick={() => app.setSpeaker(name, ids)}>
        <span class="name">{name}</span>{#if i < 9}<span class="key">{mod}{i + 1}</span>{/if}
      </button>
    {/each}
    <p class="hint">
      {#if !speakers.length}
        Press {mod}1 to label this passage Speaker 1 and move to the next; {mod}2 for Speaker 2. Rename them here afterwards.
      {:else}
        {mod}1{speakers.length > 1 ? `–${mod}${Math.min(speakers.length, 9)}` : ""} label the passage and move to the next.
        {#if speakers.length < 9}{mod}{speakers.length + 1} adds a speaker.{/if}
        Shift-click to select several passages.
      {/if}
    </p>
  </section>
{/snippet}

{#if ids.length > 1 && doc}
  <div class="insp">
    <section>
      <strong>{ids.length} passages selected</strong>
      <p class="hint">Shift-click another passage to change the run, or click one passage to go back.</p>
    </section>
    {@render speakerSection()}
  </div>
{:else if seg && found}
  <div class="insp">
    <section>
      <div class="section-title">Quotations</div>
      {#each quotes as q (q.id)}
        <div class="quote" class:selected={q.id === app.selectedQuoteID} role="presentation" onclick={() => (app.selectedQuoteID = q.id)}>
          <div class="qtext">“{q.text}”</div>
          <div class="codes">
            {#each q.codeIDs as id (id)}
              {@const c = core.findCode(p, id)}
              {#if c}
                <span class="chip" style="--c:{core.colorOf(c)}">
                  <span class="dot" style="background:{core.colorOf(c)}"></span>{c.name}
                  <button class="plain x" title="Remove this code" onclick={(e) => { e.stopPropagation(); app.edit((p) => core.removeCode(p, q.id, id)); }}>✕</button>
                </span>
              {/if}
            {/each}
            <button class="plain add" title="Add a code" onclick={() => app.openPicker({ kind: "quotation", id: q.id })}>＋</button>
          </div>
          <input class="comment" placeholder="Add a comment" value={q.comment}
                 oninput={(e) => app.type(`comment-${q.id}`, () => (q.comment = e.currentTarget.value))} />
        </div>
      {:else}
        <p class="hint">Highlight words in the passage and press {mod}K to code them.</p>
      {/each}
      <button class="wide" onclick={() => app.openPicker({ kind: "passage", segID: seg.id })}>Code Whole Passage…</button>
    </section>

    {#if found.doc.kind === "transcript" && seg.end > seg.start}
      <section>
        <div class="section-title">Time</div>
        <div class="time">
          <span>{core.clock(seg.start)} – {core.clock(seg.end)}</span>
          {#if player.docID === found.doc.id && player.url}
            <button onclick={() => player.play(seg.start)}>▶ Play Passage</button>
          {/if}
        </div>
      </section>
    {/if}

    {@render speakerSection()}

    <section>
      <div class="section-title">Text</div>
      <textarea bind:this={textArea} bind:value={draft} rows="6" onblur={commitText}></textarea>
      <p class="hint">Codes stay on their words when you edit. Put the cursor where the passage should break and choose Split, or in the document click where it should break and press {mod}{isMac ? "⌥" : "Alt+"}K.</p>
    </section>

    <section>
      <div class="section-title">Note</div>
      <textarea rows="3" placeholder="Add a note about this passage" value={seg.memo ?? ""}
                oninput={(e) => app.type(`note-${seg.id}`, () => (seg.memo = e.currentTarget.value))}></textarea>
    </section>

    <section class="actions">
      <div class="section-title">Passage</div>
      <button onmousedown={(e) => e.preventDefault()} onclick={split}>Split at Cursor</button>
      <button disabled={isLast} onclick={() => app.edit((p) => core.mergeWithNext(p, seg.id))}>Merge with Next</button>
      <button onclick={() => app.edit((p) => { const s = core.insertSegment(p, found.doc.id, seg.id); if (s) { app.selectSegment(s.id); app.reveal = s.id; } })}>Insert Passage After</button>
      <button class="danger" onclick={() => app.edit((p) => core.deleteSegment(p, seg.id))}>Delete Passage</button>
    </section>
  </div>
{:else}
  <div class="empty">
    <p>Select a passage to see its quotations, speaker and note, and to edit its text.</p>
    <p class="tertiary">Highlight words and press {mod}K to code them. {isMac ? "⌥⌘↑ and ⌥⌘↓" : "Ctrl+Alt+↑ and Ctrl+Alt+↓"} move between passages.</p>
  </div>
{/if}

<style>
  .insp { padding: 14px; display: flex; flex-direction: column; gap: 18px; }
  section { display: flex; flex-direction: column; gap: 6px; }
  .quote { padding: 8px; border-radius: 8px; background: var(--bg-raised); border: 1px solid var(--line); display: flex; flex-direction: column; gap: 6px; }
  .quote.selected { border-color: var(--accent); }
  .qtext { font-size: 13px; user-select: text; }
  .codes { display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
  .chip { display: inline-flex; align-items: center; gap: 4px; font-size: 12px; padding: 1px 4px 1px 7px; border-radius: 99px; background: color-mix(in srgb, var(--c) 16%, transparent); }
  .x { font-size: 10px; color: var(--text-2); }
  .add { color: var(--text-2); }
  .comment { font-size: 12px; padding: 3px 6px; background: transparent; }
  .wide { width: 100%; }
  .time { display: flex; align-items: center; justify-content: space-between; gap: 8px; font-size: 13px; font-variant-numeric: tabular-nums; }
  .hint { font-size: 12px; color: var(--text-3); margin: 0; }
  .actions button { text-align: left; }
  .danger { color: var(--danger); }
  .speaker { display: flex; align-items: center; gap: 8px; text-align: left; }
  .speaker .name { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .speaker.current { border-color: var(--accent); background: var(--accent-soft); }
  .key { color: var(--text-3); font-size: 12px; font-variant-numeric: tabular-nums; }
  .empty { padding: 24px 18px; font-size: 13px; color: var(--text-2); }
</style>
