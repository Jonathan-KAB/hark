<script lang="ts">
  import { similar } from "$lib/similar.svelte";

  const s = similar;
  const first = $derived(s.dialog === "first");
  const chosen = $derived(s.models.find((m) => m.id === s.model));
  const mb = (bytes: number) => `${Math.round(bytes / 1_000_000)} MB`;
  const action = $derived(chosen?.downloaded ? (first ? "Find Similar" : "Done") : `Download ${chosen ? mb(chosen.size) : ""}${first ? " and Search" : ""}`);
</script>

{#if s.dialog}
  <div class="scrim" role="presentation" onkeydown={(e) => { if (e.key === "Escape") s.closeDialog(); }}>
    <div class="dialog" role="dialog" aria-label="Similar passages model">
      <h2>{first ? "Choose a model for similar passages" : "Similar passages model"}</h2>
      <p class="secondary">
        Hark compares passages by meaning with a small model that runs on this computer, so nothing is uploaded.
        {first ? "It's downloaded once and used for every search." : ""}
      </p>

      <div class="models" role="radiogroup" aria-label="Model">
        {#each s.models as m (m.id)}
          <label class="model" class:on={m.id === s.model}>
            <input type="radio" name="similar-model" value={m.id} checked={m.id === s.model} disabled={!!s.download} onchange={() => s.setModel(m.id)} />
            <span class="what">
              <strong>{m.label}</strong>
              <span class="secondary">{m.detail}</span>
            </span>
            <span class="size tertiary">{m.downloaded ? "Downloaded" : mb(m.size)}</span>
          </label>
        {/each}
      </div>

      {#if s.download}
        <div class="progress">
          <span class="secondary small">Downloading… {Math.round(s.download.fraction * 100)}%</span>
          <progress max="1" value={s.download.fraction}></progress>
        </div>
      {/if}

      <div class="buttons">
        <span class="spacer"></span>
        <button onclick={() => s.closeDialog()}>{s.download ? "Cancel Download" : first ? "Not Now" : "Cancel"}</button>
        <button class="primary" disabled={!!s.download || !chosen} onclick={() => s.downloadAndContinue()}>{action}</button>
      </div>
    </div>
  </div>
{/if}

<style>
  .scrim { position: fixed; inset: 0; z-index: 90; background: rgba(0,0,0,.18); display: flex; justify-content: center; align-items: flex-start; padding-top: 10vh; }
  .dialog { width: 500px; max-width: calc(100vw - 32px); background: var(--bg-raised); border: 1px solid var(--line); border-radius: 12px; box-shadow: var(--shadow); padding: 18px; display: flex; flex-direction: column; gap: 10px; }
  h2 { font-size: 16px; }
  p { margin: 0; font-size: 13px; }
  .small { font-size: 12px; }
  .models { display: flex; flex-direction: column; gap: 6px; }
  .model { display: flex; align-items: center; gap: 10px; padding: 8px 10px; border: 1px solid var(--line); border-radius: 8px; background: var(--bg); }
  .model.on { border-color: var(--accent); background: var(--accent-soft); }
  .model input { accent-color: var(--accent); }
  .what { display: flex; flex-direction: column; flex: 1; font-size: 13px; }
  .size { font-size: 12px; white-space: nowrap; }
  .progress { display: flex; flex-direction: column; gap: 4px; }
  progress { width: 100%; accent-color: var(--accent); }
  .buttons { display: flex; gap: 8px; margin-top: 4px; }
  .spacer { flex: 1; }
</style>
