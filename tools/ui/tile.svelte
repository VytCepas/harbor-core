<!-- One tile of the strip (harbor#738): a link to its panel, its headline, and what the run said. -->
<script lang="ts">
  import type { TileView } from "./render.ts";

  let { v }: { v: TileView } = $props();
</script>

<a class="tile" id="t-{v.id}" href="#p-{v.id}" data-tone={v.tone} title="{v.title}: {v.value}"><span class="label">{v.title}</span><span class="value">{v.value}</span><span class="ctx">{v.ctx}</span></a>
