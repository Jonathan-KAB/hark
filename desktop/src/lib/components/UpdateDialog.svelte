<script lang="ts">
  import { updater } from "$lib/updater.svelte";
  import { howToInstall, installerFor, plainNotes, versionOf } from "$lib/updates";
  import * as os from "$lib/platform";

  const s = $derived(updater.shown);
  const close = () => (updater.shown = null);
  const focus = (el: HTMLElement) => el.focus();
</script>

{#if s}
  <div class="scrim" role="presentation" onkeydown={(e) => { if (e.key === "Escape") close(); }}>
    <div class="dialog" role="dialog" aria-label="Software update">
      {#if s.kind === "available"}
        {@const file = installerFor(s.release, s.install)}
        <h2>Hark {versionOf(s.release)} is available</h2>
        <p class="secondary">You have {s.current}.</p>
        {#if plainNotes(s.release.body)}<div class="notes">{plainNotes(s.release.body)}</div>{/if}
        <p class="secondary small">
          {#if file}{howToInstall(s.install)}{:else}The installer for your system isn't on the release yet. Try again in a few minutes, or get it from the release page.{/if}
        </p>
        <div class="buttons">
          {#if s.userInitiated}<span></span>{:else}<button onclick={() => updater.skip()}>Skip This Version</button>{/if}
          <span class="spacer"></span>
          <button onclick={close}>Later</button>
          <button class="primary" use:focus onclick={() => updater.download()}>{file ? "Download" : "Open Release Page"}</button>
        </div>
      {:else if s.kind === "current"}
        <h2>Hark is up to date</h2>
        <p class="secondary">You have the latest version, {s.current}.</p>
        <div class="buttons"><span class="spacer"></span><button class="primary" use:focus onclick={close}>OK</button></div>
      {:else}
        <h2>Couldn't check for updates</h2>
        <p class="secondary">{s.message}</p>
        <div class="buttons">
          <button onclick={() => { close(); os.openURL("https://github.com/Jonathan-KAB/hark/releases/latest"); }}>Open Releases</button>
          <span class="spacer"></span>
          <button class="primary" use:focus onclick={close}>OK</button>
        </div>
      {/if}
    </div>
  </div>
{/if}

<style>
  .scrim { position: fixed; inset: 0; z-index: 90; background: rgba(0,0,0,.18); display: flex; justify-content: center; align-items: flex-start; padding-top: 14vh; }
  .dialog { width: 440px; max-width: calc(100vw - 32px); background: var(--bg-raised); border: 1px solid var(--line); border-radius: 12px; box-shadow: var(--shadow); padding: 18px; display: flex; flex-direction: column; gap: 8px; }
  h2 { font-size: 16px; }
  p { margin: 0; font-size: 13px; }
  .small { font-size: 12px; }
  .notes { font-size: 13px; white-space: pre-wrap; max-height: 220px; overflow: auto; background: var(--bg); border: 1px solid var(--line); border-radius: 8px; padding: 8px 10px; user-select: text; }
  .buttons { display: flex; gap: 8px; margin-top: 6px; }
  .spacer { flex: 1; }
</style>
