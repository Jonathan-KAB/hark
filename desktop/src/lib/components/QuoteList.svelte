<script lang="ts">
  import { app } from "$lib/app.svelte";
  import * as core from "$lib/core";
  import type { Quotation } from "$lib/core";

  let { quotes, accent }: { quotes: Quotation[]; accent: (q: Quotation) => string } = $props();
  const p = $derived(app.project);
  // Grouped by document, in project order, passages in reading order.
  const byDoc = $derived(
    p.documents
      .map((d) => {
        const order = new Map(d.segments.map((s, i) => [s.id, i]));
        const qs = quotes.filter((q) => q.documentID === d.id)
          .sort((a, b) => (order.get(a.segmentID) ?? 0) - (order.get(b.segmentID) ?? 0) || a.location - b.location);
        return { doc: d, qs };
      })
      .filter((x) => x.qs.length),
  );
</script>

{#each byDoc as { doc, qs } (doc.id)}
  <div class="doc">
    <div class="doc-head"><strong>{doc.name}</strong> <span class="tertiary">{qs.length}</span></div>
    {#each qs as q (q.id)}
      <div class="quote" style="--c:{accent(q)}">
        <div class="body">
          <div class="text">“{q.text}”</div>
          <div class="cite tertiary">{core.citation(p, q)}{#if q.comment} · <em>{q.comment}</em>{/if}</div>
        </div>
        <button class="plain link" onclick={() => app.showInContext(q)}>Show in Context</button>
      </div>
    {/each}
  </div>
{:else}
  <p class="tertiary">No quotations yet.</p>
{/each}

<style>
  .doc { display: flex; flex-direction: column; gap: 6px; }
  .doc-head { font-size: 13px; }
  .quote { display: flex; gap: 12px; align-items: flex-end; padding: 10px 12px; border: 1px solid var(--line); border-left: 3px solid var(--c); border-radius: 8px; background: var(--bg-raised); }
  .body { flex: 1; min-width: 0; }
  .text { user-select: text; }
  .cite { font-size: 12px; margin-top: 2px; }
  .link { color: var(--accent); font-size: 12px; white-space: nowrap; }
</style>
