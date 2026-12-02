<!-- The page's <main> (harbor#738): the heading, the strip of tiles, the tab buttons and every panel. render.ts wraps it in the fixed shell. -->
<script lang="ts">
  import PanelSection from "./panel.svelte";
  import type { PanelView, TileView } from "./render.ts";
  import Tile from "./tile.svelte";

  let { host, mode, tabs, tiles, panels }: { host: string; mode: string; tabs: readonly { id: string; title: string }[]; tiles: readonly TileView[]; panels: readonly PanelView[] } = $props();
</script>

<main><h1>Harbor <span class="muted">console · {host} · {mode}</span></h1><div class="strip" id="strip">{#each tiles as t (t.id)}<Tile v={t} />{/each}</div>{#if tabs.length > 0}<nav aria-label="Tabs">{#each tabs as t, i (t.id)}<button type="button" data-tab-btn={t.id} aria-pressed={i === 0 ? "true" : "false"}>{t.title}</button>{/each}<a class="navlink" href="/data">Data</a></nav>{/if}<div id="panels">{#each panels as p (p.id)}<PanelSection v={p} />{/each}</div><p class="foot">Every figure is derived when the page loads and names its source command. Shown only on this Mac.</p></main>
