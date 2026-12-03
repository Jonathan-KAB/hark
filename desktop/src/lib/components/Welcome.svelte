<script lang="ts">
  import { app } from "$lib/app.svelte";
  import { mod } from "$lib/platform";
</script>

<div class="welcome">
  <div class="logo" aria-hidden="true"><span></span><span></span><span></span><span></span><span></span></div>
  <h1>Start a project</h1>
  <p class="secondary">Bring in interviews and documents, then code them to find the themes. Everything stays on your computer.</p>
  <div class="cards">
    <button class="card" onclick={() => app.importFiles()}>
      <strong>Import</strong>
      <span class="secondary">Recordings are transcribed on this computer. Word, OpenDocument, PDF and text files too; lines like “Interviewer: …” become speakers.</span>
    </button>
    <button class="card" onclick={() => app.openProject()}>
      <strong>Open a project</strong>
      <span class="secondary">Continue with a .hark project, including ones made in Hark for Mac.</span>
    </button>
  </div>
  <p class="tertiary foot">Then highlight words, press {mod}K, type a code and press Enter.<br />Drop files anywhere on this window to import them.</p>
</div>

<style>
  .welcome { height: 100%; display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; padding: 32px; gap: 10px; }
  .logo { display: flex; gap: 5px; align-items: center; height: 54px; margin-bottom: 6px; }
  .logo span { width: 6px; border-radius: 3px; background: linear-gradient(#5c45f2, #1a9eed); }
  .logo span:nth-child(1) { height: 22px; } .logo span:nth-child(2) { height: 44px; } .logo span:nth-child(3) { height: 54px; }
  .logo span:nth-child(4) { height: 34px; } .logo span:nth-child(5) { height: 18px; }
  h1 { font-size: 26px; }
  p { max-width: 520px; margin: 0; }
  .cards { display: flex; gap: 14px; margin: 20px 0; flex-wrap: wrap; justify-content: center; }
  .card { width: 250px; text-align: left; padding: 16px 18px; border-radius: 12px; display: flex; flex-direction: column; gap: 6px; }
  .card strong { font-size: 15px; }
  .card span { font-size: 13px; }
  .foot { font-size: 13px; line-height: 1.6; }
</style>
