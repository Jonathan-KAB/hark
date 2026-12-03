<script lang="ts">
  import { player } from "$lib/player.svelte";
  import { clock } from "$lib/core";
  import { isMac } from "$lib/platform";

  let audio = $state<HTMLAudioElement>();
  $effect(() => { player.attach(audio ?? null); return () => player.attach(null); });

  const RATES = [0.75, 1, 1.25, 1.5, 2];
  const playKey = isMac ? "⌘P" : "Ctrl+P";
  const skipKeys = isMac ? "⌥⌘← / ⌥⌘→" : "Ctrl+Alt+← / Ctrl+Alt+→";
</script>

<div class="bar" role="toolbar" aria-label="Playback">
  {#if player.url}
    <audio bind:this={audio} src={player.url} preload="metadata"></audio>
    <button class="plain skip" title="Back 5 seconds ({skipKeys})" onclick={() => player.skip(-5)}>↺5</button>
    <button class="play" title="Play or pause ({playKey})" aria-label={player.playing ? "Pause" : "Play"} onclick={() => player.toggle()}>
      {player.playing ? "❚❚" : "▶"}
    </button>
    <button class="plain skip" title="Forward 5 seconds ({skipKeys})" onclick={() => player.skip(5)}>5↻</button>
    <span class="time">{clock(player.time)}</span>
    <input class="scrub" type="range" min="0" max={player.duration || 0} step="0.1" value={player.time}
           aria-label="Position" oninput={(e) => player.seek(+e.currentTarget.value)} />
    <span class="time tertiary">{clock(player.duration)}</span>
    <select title="Speed" value={player.rate} onchange={(e) => player.setRate(+e.currentTarget.value)}>
      {#each RATES as r}<option value={r}>{r}×</option>{/each}
    </select>
  {:else if player.missing}
    <span class="secondary">Hark can't find this transcript's recording, so it can't be played. Put it next to the project file to play it.</span>
  {/if}
</div>

<style>
  .bar { display: flex; align-items: center; gap: 10px; padding: 8px 16px; border-top: 1px solid var(--line); background: var(--bg-side); font-size: 13px; }
  .play { width: 34px; height: 30px; border-radius: 15px; padding: 0; font-size: 12px; }
  .skip { font-size: 12px; color: var(--text-2); }
  .time { font-variant-numeric: tabular-nums; min-width: 42px; }
  .scrub { flex: 1; accent-color: var(--accent); padding: 0; background: none; border: none; }
  select { font-size: 12px; }
</style>
