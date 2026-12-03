import type { MenuItem } from "./components/Menu.svelte";

/** The app's one context menu; ContextMenu.svelte draws it. */
export const contextMenu = $state<{ open: { x: number; y: number; items: MenuItem[] } | null }>({ open: null });

export function showContextMenu(e: MouseEvent, items: MenuItem[]) {
  e.preventDefault();
  e.stopPropagation();
  contextMenu.open = { x: e.clientX, y: e.clientY, items };
}
