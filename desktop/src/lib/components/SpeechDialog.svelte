<script lang="ts">
  import { transcriber, LANGUAGES } from "$lib/transcriber.svelte";

  const t = transcriber;
  const first = $derived(t.dialog === "first");
  const chosen = $derived(t.models.find((m) => m.id === t.model));
  const mb = (bytes: number) => `${Math.round(bytes / 1_000_000)} MB`;
  const action = $derived(chosen?.downloaded ? (first ? "Transcribe" : "Done") : `Download ${chosen ? mb(chosen.size) : ""}${first ? " and Transcribe" : ""}`);
</script>

{#if t.dialog}
  <div class="scrim" role="presentation" onkeydown={(e) => { if (e.key === "Escape") t.closeDialog(); }}>
    <div class="dialog" role="dialog" aria-label="Speech model">
      <h2>{first ? "Choose a speech model" : "Speech model"}</h2>
      <p class="secondary">
        Hark transcribes on this computer with Whisper, so recordings never leave it.
        {first ? "The model is downloaded once and used for every recording." : ""}
      </p>

      <div class="models" role="radiogroup" aria-label="Model">
        {#each t.models as m (m.id)}
          <label class="model" class:on={m.id === t.model}>
            <input type="radio" name="model" value={m.id} checked={m.id === t.model} disabled={!!t.download} onchange={() => t.setModel(m.id)} />
            <span class="what">
              <strong>{m.label}</strong>
              <span class="secondary">{m.detail}</span>
            </span>
            <span class="size tertiary">{m.downloaded ? "Downloaded" : mb(m.size)}</span>
          </label>
        {/each}
      </div>

      <label class="language">Language
        <select value={t.language} onchange={(e) => t.setLanguage(e.currentTarget.value)}>
          {#each LANGUAGES as [code, name]}<option value={code}>{name}</option>{/each}
        </select>
      </label>
      <p class="tertiary small">Choosing the language helps with short recordings and strong accents.</p>

      {#if t.download}
        <div class="progress">
          <span class="secondary small">Downloading… {Math.round(t.download.fraction * 100)}%</span>
          <progress max="1" value={t.download.fraction}></progress>
        </div>
      {/if}

      <div class="buttons">
        <span class="spacer"></span>
        <button onclick={() => t.closeDialog()}>{t.download ? "Cancel Download" : first ? "Not Now" : "Cancel"}</button>
        <button class="primary" disabled={!!t.download || !chosen} onclick={() => t.downloadAndContinue()}>{action}</button>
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
  .language { display: flex; align-items: center; gap: 8px; font-size: 13px; }
  .progress { display: flex; flex-direction: column; gap: 4px; }
  progress { width: 100%; accent-color: var(--accent); }
  .buttons { display: flex; gap: 8px; margin-top: 4px; }
  .spacer { flex: 1; }
</style>
