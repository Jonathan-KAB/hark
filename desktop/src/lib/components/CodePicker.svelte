<script lang="ts">
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";
  import type { Code } from "$lib/core";

  const p = $derived(app.project);
  let query = $state("");
  let active = $state(0);
  let list = $state<HTMLElement>();

  const target = $derived(app.picker);
  const subject = $derived.by(() => {
    const t = target;
    if (!t) return "";
    if (t.kind === "selection") return core.findSegment(p, t.segID)?.seg.text.slice(t.location, t.location + t.length) ?? "";
    if (t.kind === "quotation") return p.quotations.find((q) => q.id === t.id)?.text ?? "";
    if (t.kind === "search") {
      const n = core.searchMatches(p, t.term).length;
      return `Every sentence containing “${t.term}” in all documents (${n} found)`;
    }
    return core.findSegment(p, t.segID)?.seg.text ?? "";
  });
  const already = $derived.by(() => {
    const t = target;
    return new Set(t?.kind === "quotation" ? p.quotations.find((q) => q.id === t.id)?.codeIDs ?? [] : []);
  });

  type Row = { heading: string } | { code: Code } | { create: string };
  const rows = $derived.by((): Row[] => {
    const q = query.trim().toLowerCase();
    const groupName = (c: Code) => (c.groupID ? core.findGroup(p, c.groupID)?.name ?? "" : "");
    const visible = (c: Code) => !already.has(c.id);
    if (q) {
      const matches = p.codes.filter((c) => visible(c) && (c.name.toLowerCase().includes(q) || groupName(c).toLowerCase().includes(q)))
        .sort((a, b) => Number(!a.name.toLowerCase().startsWith(q)) - Number(!b.name.toLowerCase().startsWith(q)) || a.name.localeCompare(b.name));
      const exact = p.codes.some((c) => c.name.toLowerCase() === q);
      return [...matches.map((code) => ({ code })), ...(exact ? [] : [{ create: query.trim() }])];
    }
    const out: Row[] = [];
    const recent = app.recentCodes.filter(visible);
    if (recent.length && p.codes.length > 6) out.push({ heading: "Recent" }, ...recent.map((code) => ({ code })));
    for (const g of [...p.groups].sort((a, b) => a.name.localeCompare(b.name))) {
      const codes = core.codesIn(p, g.id).filter(visible).sort((a, b) => a.name.localeCompare(b.name));
      if (codes.length) out.push({ heading: g.name }, ...codes.map((code) => ({ code })));
    }
    const loose = p.codes.filter((c) => !c.groupID && visible(c)).sort((a, b) => a.name.localeCompare(b.name));
    if (loose.length) out.push(...(p.groups.length ? [{ heading: "No group" }] : []), ...loose.map((code) => ({ code })));
    return out;
  });
  const choices = $derived(rows.filter((r) => !("heading" in r)));
  $effect(() => { query; active = 0; });
  $effect(() => { list?.querySelector(".active")?.scrollIntoView({ block: "nearest" }); });

  function choose(r: Row | undefined) {
    if (!r || "heading" in r) return;
    if ("code" in r) app.applyCode({ id: r.code.id });
    else app.applyCode({ name: r.create });
  }

  function onKey(e: KeyboardEvent) {
    if (e.key === "ArrowDown") { e.preventDefault(); active = Math.min(choices.length - 1, active + 1); }
    else if (e.key === "ArrowUp") { e.preventDefault(); active = Math.max(0, active - 1); }
    else if (e.key === "Enter") { e.preventDefault(); choose(choices[active]); }
    else if (e.key === "Escape") { e.preventDefault(); app.picker = null; }
  }

  const focus = (el: HTMLElement) => el.focus();
</script>

<div class="scrim" role="presentation" onmousedown={(e) => { if (e.target === e.currentTarget) app.picker = null; }}>
  <div class="picker" role="dialog" aria-label="Code">
    <div class="subject">{target?.kind === "search" ? subject : `“${subject.length > 140 ? subject.slice(0, 140) + "…" : subject}”`}</div>
    <input use:focus bind:value={query} onkeydown={onKey} placeholder={p.codes.length ? "Find or create a code" : "Name a code, then press Enter"} />
    <div class="list" bind:this={list}>
      {#each rows as r}
        {#if "heading" in r}
          <div class="heading">{r.heading}</div>
        {:else}
          {@const i = choices.indexOf(r)}
          <button class="choice" class:active={i === active} onmouseenter={() => (active = i)} onclick={() => choose(r)}>
            {#if "code" in r}
              <span class="dot" style="background:{core.colorOf(r.code)}"></span>
              <span class="name">{r.code.name}</span>
              {#if query && r.code.groupID}<span class="tertiary">{core.findGroup(p, r.code.groupID)?.name}</span>{/if}
            {:else}
              <span class="plus">＋</span><span class="name">Create “{r.create}”</span>
            {/if}
          </button>
        {/if}
      {:else}
        <p class="tertiary empty">No codes yet. Type a name to create the first one.</p>
      {/each}
    </div>
    <div class="footer">
      <span class="tertiary">Return applies · Esc cancels</span>
      {#if p.groups.length}
        <label class="tertiary">New codes go in
          <select bind:value={app.pickerGroupID}>
            <option value={null}>No group</option>
            {#each p.groups as g (g.id)}<option value={g.id}>{g.name}</option>{/each}
          </select>
        </label>
      {/if}
    </div>
  </div>
</div>

<style>
  .scrim { position: fixed; inset: 0; z-index: 80; background: rgba(0,0,0,.18); display: flex; justify-content: center; align-items: flex-start; padding-top: 12vh; }
  .picker { width: 460px; max-width: calc(100vw - 32px); background: var(--bg-raised); border: 1px solid var(--line); border-radius: 12px; box-shadow: var(--shadow); padding: 12px; display: flex; flex-direction: column; gap: 8px; }
  .subject { font-size: 13px; color: var(--text-2); overflow: hidden; display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; }
  input { width: 100%; font-size: 15px; padding: 8px 10px; }
  .list { max-height: 300px; overflow: auto; display: flex; flex-direction: column; }
  .heading { font-size: 11px; font-weight: 650; color: var(--text-3); padding: 8px 8px 2px; }
  .choice { display: flex; align-items: center; gap: 8px; border: none; background: none; padding: 5px 8px; border-radius: 6px; text-align: left; }
  .choice.active { background: var(--accent); color: white; }
  .choice.active .tertiary { color: rgba(255,255,255,.75); }
  .name { flex: 1; }
  .plus { width: 8px; text-align: center; }
  .empty { padding: 8px; margin: 0; font-size: 13px; }
  .footer { display: flex; justify-content: space-between; align-items: center; font-size: 12px; gap: 8px; }
  .footer select { font-size: 12px; margin-left: 4px; }
</style>
