<!--
  One panel section (harbor#738): header, the command it ran and when, then its body. render.ts decides every string; each one here is
  Svelte text or a Svelte attribute, escaped on output. Siblings sit on one line: the suites read this HTML byte for byte.
-->
<script lang="ts">
  import ObligationsBody from "./obligations-body.svelte";
  import type { PanelView } from "./render.ts";

  let { v }: { v: PanelView } = $props();
  const NL = "\n"; // a line break inside <pre>, between two spans
</script>

<section class="panel" id="p-{v.id}" data-tab={v.tab} data-tone={v.tone} tabindex="-1"><header><h2>{v.title}</h2><span class="chip" data-tone={v.tone}>{v.chip}</span><button type="button" class="ghost" data-run={v.id} aria-label="Re-run {v.title}">re-run</button></header><p class="src"><code>{v.cmd}</code><span>{#if v.ran}ran <time datetime={v.ran.iso}>{v.ran.local}</time>{v.ran.after}{:else}not yet run{/if}</span></p>{#if v.note}<p class="note">{v.note}</p>{/if}{#if v.status !== null}<p class="status" data-tone={v.tone}>{v.status}</p>{:else if v.body?.kind === "text"}<pre>{#each v.body.lines as l, i}{#if i > 0}{NL}{/if}<span class={l.cls}>{l.text}</span>{/each}{#if v.body.more > 0}{NL}<span class="muted">… {v.body.more} more lines</span>{/if}</pre>{#if v.body.foldedCount > 0}<details><summary>{v.body.foldedCount} healthy lines</summary><pre>{v.body.folded.join("\n")}</pre></details>{/if}{:else if v.body?.kind === "table"}<div class="scroll"><table><thead><tr>{#each v.body.head as h}<th scope="col">{h}</th>{/each}{#if v.body.kicks}<th scope="col"><span class="sr">run</span></th>{/if}{#if v.body.claudes}<th scope="col"><span class="sr">claude</span></th>{/if}</tr></thead><tbody>{#each v.body.rows as r}<tr>{#each r.cells as c}<td>{c}</td>{/each}{#if v.body.kicks}{#if r.kick}<td><button type="button" class="ghost" data-kick={r.kick}>run now</button></td>{:else}<td></td>{/if}{/if}{#if v.body.claudes}{#if r.claude}<td><button type="button" class="ghost" data-claude={r.claude}>open claude</button></td>{:else}<td></td>{/if}{/if}</tr>{/each}</tbody></table></div>{:else if v.body?.kind === "obligations"}<ObligationsBody m={v.body.m} />{/if}</section>
