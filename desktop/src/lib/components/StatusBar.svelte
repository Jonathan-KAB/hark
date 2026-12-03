<script lang="ts">
  import { app } from "$lib/app.svelte";
  import { quotationsIn } from "$lib/core";
  import { mod } from "$lib/platform";

  const doc = $derived(app.currentDoc);
  const words = $derived(doc ? doc.segments.reduce((n, s) => n + (s.text.match(/\S+/g)?.length ?? 0), 0) : 0);
  const quotes = $derived(doc ? doc.segments.reduce((n, s) => n + quotationsIn(app.project, s.id).length, 0) : 0);
</script>

<footer>
  {#if app.busy}
    <span class="secondary">Importing…</span>
  {:else if app.notice}
    <span class:error={app.notice.error}>{app.notice.error ? "⚠︎ " : ""}{app.notice.text}</span>
    <button class="plain" aria-label="Dismiss" onclick={() => (app.notice = null)}>✕</button>
  {:else}
    <span class="tertiary">{app.path ? "Saved automatically" : app.project.documents.length ? `Not saved yet. Press ${mod}S to save the project.` : "Ready"}</span>
  {/if}
  <span class="spacer"></span>
  {#if doc}<span class="tertiary">{doc.segments.length} passages · {words} words · {quotes} quotations</span>{/if}
</footer>

<style>
  footer { grid-area: status; display: flex; align-items: center; gap: 8px; padding: 5px 14px; border-top: 1px solid var(--line); font-size: 13px; background: var(--bg-side); }
  .spacer { flex: 1; }
  .error { color: var(--danger); }
</style>
