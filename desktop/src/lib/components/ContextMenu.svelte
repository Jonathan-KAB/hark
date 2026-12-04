<script lang="ts">
  import { contextMenu } from "$lib/contextmenu.svelte";
  let el = $state<HTMLElement>();
  // Keep the menu on screen.
  const pos = $derived.by(() => {
    if (!contextMenu.open) return { x: 0, y: 0 };
    const w = el?.offsetWidth ?? 220, h = el?.offsetHeight ?? 200;
    return { x: Math.min(contextMenu.open.x, window.innerWidth - w - 6), y: Math.min(contextMenu.open.y, window.innerHeight - h - 6) };
  });
</script>

<svelte:window onmousedown={(e) => { if (contextMenu.open && !el?.contains(e.target as Node)) contextMenu.open = null; }}
               onkeydown={(e) => { if (e.key === "Escape") contextMenu.open = null; }} onblur={() => (contextMenu.open = null)} />

{#if contextMenu.open}
  <div class="ctx" role="menu" bind:this={el} style="left:{pos.x}px; top:{pos.y}px">
    {#each contextMenu.open.items as item}
      {#if item.separator}<hr />
      {:else if item.heading}<div class="heading">{item.heading}</div>
      {:else}
        <button role="menuitem" class:danger={item.danger} disabled={item.disabled}
                onclick={() => { const a = item.action; contextMenu.open = null; a?.(); }}>
          <span class="check">{item.checked ? "✓" : ""}</span><span class="label">{item.label}</span>
          {#if item.shortcut}<span class="shortcut">{item.shortcut}</span>{/if}
        </button>
      {/if}
    {/each}
  </div>
{/if}

<style>
  .ctx { position: fixed; z-index: 100; min-width: 200px; padding: 5px; background: var(--bg-raised); border: 1px solid var(--line); border-radius: 8px; box-shadow: var(--shadow); }
  button { display: flex; width: 100%; gap: 6px; border: none; background: none; padding: 4px 8px; border-radius: 5px; text-align: left; white-space: nowrap; }
  button:hover:not(:disabled) { background: var(--accent); color: white; }
  .danger { color: var(--danger); }
  .danger:hover { background: var(--danger) !important; }
  .check { width: 12px; font-size: 12px; }
  .label { flex: 1; }
  .shortcut { color: var(--text-3); font-size: 12px; padding-left: 16px; }
  button:hover:not(:disabled) .shortcut { color: rgba(255,255,255,.8); }
  .heading { font-size: 11px; color: var(--text-3); padding: 6px 8px 2px 26px; }
  hr { border: none; border-top: 1px solid var(--line); margin: 4px 6px; }
</style>
