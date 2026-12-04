<script lang="ts">
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";
  import QuoteList from "./QuoteList.svelte";

  let { id }: { id: string } = $props();
  const p = $derived(app.project);
  const group = $derived(core.findGroup(p, id));
  const codes = $derived(core.codesIn(p, id).sort((a, b) => a.name.localeCompare(b.name)));
  const quotes = $derived(core.quotationsInGroup(p, id));
  const ids = $derived(new Set(codes.map((c) => c.id)));
  const accent = (q: core.Quotation) => {
    const c = core.findCode(p, q.codeIDs.find((x) => ids.has(x)) ?? "");
    return c ? core.colorOf(c) : "var(--line)";
  };
</script>

{#if group}
  <div class="page"><div class="page-inner">
    <input class="name" value={group.name} aria-label="Group name"
           onchange={(e) => { const v = e.currentTarget.value.trim(); if (v) app.edit(() => (group.name = v)); }} />
    <div class="sub">
      <span class="secondary">{codes.length} code{codes.length === 1 ? "" : "s"} · {quotes.length} quotation{quotes.length === 1 ? "" : "s"}</span>
      <button disabled={!codes.length} onclick={() => app.exportReport(codes.map((c) => c.id), group.name)}
              title="This theme's codes and every quotation, with sources, as a Word document">Report (Word)…</button>
    </div>

    <div>
      <div class="section-title">Description</div>
      <textarea rows="3" placeholder="What is this theme about? This goes into your write-up."
                value={group.memo ?? ""} oninput={(e) => app.type(`gmemo-${id}`, () => (group.memo = e.currentTarget.value))}></textarea>
    </div>

    <div>
      <div class="section-title">Codes</div>
      {#if codes.length}
        <table>
          <thead><tr><th>Code</th><th>Definition</th><th class="num">Quotations</th></tr></thead>
          <tbody>
            {#each codes as c (c.id)}
              <tr class="link" onclick={() => app.open({ kind: "code", id: c.id })}>
                <td><span class="dot" style="background:{core.colorOf(c)}"></span> {c.name}</td>
                <td class="secondary">{c.definition ?? ""}</td>
                <td class="num">{core.quotationsWith(p, c.id).length}</td>
              </tr>
            {/each}
          </tbody>
        </table>
      {:else}
        <p class="tertiary">No codes in this group yet. Right-click a code in the sidebar and choose this group, or pick it on the code's page.</p>
      {/if}
    </div>

    <QuoteList {quotes} {accent} />
    <button class="danger" onclick={() => app.edit((p) => core.deleteGroup(p, id))}>Delete Group (Keep Its Codes)</button>
  </div></div>
{/if}

<style>
  .name { font-size: 24px; font-weight: 650; border: 1px solid transparent; background: none; padding: 2px 6px; margin-left: -6px; }
  .name:hover { border-color: var(--line); }
  .sub { margin-top: -18px; font-size: 13px; display: flex; align-items: center; justify-content: space-between; gap: 12px; }
  tr.link:hover td { background: var(--bg-hover); }
  .danger { color: var(--danger); align-self: flex-start; }
</style>
