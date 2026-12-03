<script lang="ts" module>
  export interface MenuItem {
    label?: string;
    action?: () => void;
    disabled?: boolean;
    danger?: boolean;
    checked?: boolean;
    shortcut?: string;
    separator?: boolean;
    heading?: string;
  }
</script>

<script lang="ts">
  import type { Snippet } from "svelte";

  let { items, label, title = "", align = "left", plain = false }:
    { items: MenuItem[]; label: Snippet; title?: string; align?: "left" | "right"; plain?: boolean } = $props();
  let open = $state(false);
  let root: HTMLElement;

  function choose(item: MenuItem) {
    if (item.disabled) return;
    open = false;
    item.action?.();
  }
</script>

<svelte:window onmousedown={(e) => { if (open && !root.contains(e.target as Node)) open = false; }} />

<div class="menu" bind:this={root}>
  <button class:plain {title} aria-haspopup="menu" aria-expanded={open} onclick={() => (open = !open)}>
    {@render label()}
  </button>
  {#if open}
    <div class="popup" class:right={align === "right"} role="menu">
      {#each items as item}
        {#if item.separator}
          <hr />
        {:else if item.heading}
          <div class="heading">{item.heading}</div>
        {:else}
          <button role="menuitem" class="item" class:danger={item.danger} disabled={item.disabled} onclick={() => choose(item)}>
            <span class="check">{item.checked ? "✓" : ""}</span>
            <span class="label">{item.label}</span>
            {#if item.shortcut}<span class="shortcut">{item.shortcut}</span>{/if}
          </button>
        {/if}
      {/each}
    </div>
  {/if}
</div>

<style>
  .menu { position: relative; display: inline-block; }
  .popup {
    position: absolute; top: calc(100% + 4px); left: 0; z-index: 50; min-width: 210px; padding: 5px;
    background: var(--bg-raised); border: 1px solid var(--line); border-radius: 8px; box-shadow: var(--shadow);
  }
  .popup.right { left: auto; right: 0; }
  .item { display: flex; width: 100%; align-items: center; gap: 6px; border: none; background: none; padding: 4px 8px; border-radius: 5px; text-align: left; }
  .item:hover:not(:disabled) { background: var(--accent); color: white; }
  .item.danger { color: var(--danger); }
  .item.danger:hover { color: white; background: var(--danger); }
  .check { width: 12px; font-size: 12px; }
  .label { flex: 1; white-space: nowrap; }
  .shortcut { color: var(--text-3); font-size: 12px; }
  .item:hover .shortcut { color: rgba(255,255,255,.8); }
  .heading { font-size: 11px; color: var(--text-3); padding: 6px 8px 2px 26px; }
  hr { border: none; border-top: 1px solid var(--line); margin: 4px 6px; }
</style>
