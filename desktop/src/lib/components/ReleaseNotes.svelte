<script lang="ts">
  // Release notes, newest release first, with their Markdown rendered.
  import { noteBlocks, versionOf, type Release } from "$lib/updates";
  import * as os from "$lib/platform";

  let { releases, compact = false }: { releases: Release[]; compact?: boolean } = $props();

  const date = (iso?: string | null) =>
    iso ? new Date(iso).toLocaleDateString(undefined, { day: "numeric", month: "long", year: "numeric" }) : "";
</script>

<div class="notes" class:compact>
  {#each releases as r (r.tag_name)}
    <section>
      <div class="release">
        <h3>Hark {versionOf(r)}</h3>
        <span class="tertiary">{date(r.published_at)}</span>
      </div>
      {#each noteBlocks(r.body) as b}
        <svelte:element this={b.kind === "heading" ? "h4" : b.kind === "item" ? "li" : "p"}>
          {#each b.spans as s}{#if s.href}<a href={s.href} onclick={(e) => { e.preventDefault(); os.openURL(s.href!); }}>{s.text}</a>{:else if s.code}<code>{s.text}</code>{:else if s.bold}<strong>{s.text}</strong>{:else}{s.text}{/if}{/each}
        </svelte:element>
      {/each}
    </section>
  {/each}
</div>

<style>
  .notes { font-size: 13px; line-height: 1.45; max-height: min(380px, 50vh); overflow: auto; background: var(--bg); border: 1px solid var(--line); border-radius: 8px; padding: 12px 14px; user-select: text; display: flex; flex-direction: column; gap: 18px; }
  .notes.compact { max-height: 240px; gap: 12px; padding: 8px 10px; }
  .release { display: flex; align-items: baseline; gap: 8px; justify-content: space-between; margin-bottom: 4px; }
  h3 { font-size: 15px; margin: 0; }
  .compact h3 { font-size: 13px; }
  .release span { font-size: 12px; }
  h4 { font-size: 13px; margin: 8px 0 4px; }
  p { margin: 0 0 6px; }
  li { margin: 0 0 6px 18px; }
  code { font-family: ui-monospace, monospace; font-size: 12px; background: var(--bg-raised); border: 1px solid var(--line); border-radius: 4px; padding: 0 3px; }
  a { color: var(--accent); }
</style>
