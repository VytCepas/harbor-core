// Server-rendered console HTML (harbor#738), Svelte since harbor#737: every dynamic string is Svelte text or attribute, escaped
// on output; svelte/no-at-html-tags refuses {@html}. This file builds the view models; client innerHTML takes only fragments
// rendered here. Tokens: flow UI's DESIGN.md (dense dark instrument panel, healthy is silent).
import type { Component } from "svelte";
import { render } from "svelte/server";
import { obligationsModel, type ObModel } from "./obligations.ts";
import PageMain from "./page-main.svelte";
import PanelSection from "./panel.svelte";
import { displayCmd, TABS, type Panel, type Result } from "./sources.ts";
import Tile from "./tile.svelte";

/** A panel's latest result, and whether a run is in flight. */
export interface PanelState { readonly running: boolean; readonly result?: Result }
const stamp = (t: number) => new Date(t).toLocaleString("sv-SE");
const MAX_LINES = 120;
const MAX_TABLE_ROWS = 200;

/** What a panel shows under its header. */
export type Body =
  | { readonly kind: "text"; readonly lines: readonly { readonly cls: string; readonly text: string }[]; readonly more: number; readonly folded: readonly string[]; readonly foldedCount: number }
  | { readonly kind: "table"; readonly head: readonly string[]; readonly rows: readonly TableRow[]; readonly kicks: boolean; readonly claudes: boolean }
  | { readonly kind: "obligations"; readonly m: ObModel };
/** One table row: its cells, and the job label or repo directory its button acts on, "" for none. */
export interface TableRow { readonly cells: readonly string[]; readonly kick: string; readonly claude: string }
/** Everything one panel section prints. */
export interface PanelView {
  readonly id: string; readonly tab: string; readonly tone: string; readonly title: string; readonly chip: string; readonly cmd: string;
  readonly ran: { readonly iso: string; readonly local: string; readonly after: string } | null; // after: " · 5 ms · exit 0", what follows the time
  readonly note: string; readonly status: string | null; readonly body: Body | null;
}
/** Everything one tile of the strip prints. */
export interface TileView { readonly id: string; readonly title: string; readonly tone: string; readonly value: string; readonly ctx: string }

// Svelte's server output carries hydration markers (<!--[-->, <!--]-->, <!--[!-->, <!---->). This page never hydrates, so they are
// dropped: the suites read the HTML byte for byte. Text cannot hold one (Svelte escapes its `<`); an attribute value that did would only lose it.
const MARKERS = /<!--[[\]!\d-]*-->/g;
function html<P extends Record<string, unknown>>(c: Component<P>, props: P): string {
  return render(c, { props }).body.replace(MARKERS, "");
}

function lineClass(l: string): string {
  if (/^\s*(FAIL|VIOLATION)\b/.test(l)) return "bad";
  if (/^\s*WARN\b/.test(l)) return "warn";
  return "";
}
function textBody(r: Result, quiet?: RegExp): Body {
  const all = r.text.replace(/\n$/, "").split("\n");
  const loud = quiet ? all.filter((l) => !quiet.test(l)) : all;
  const folded = quiet ? all.filter((l) => quiet.test(l)) : [];
  return { kind: "text", lines: loud.slice(0, MAX_LINES).map((l) => ({ cls: lineClass(l), text: l })), more: Math.max(0, loud.length - MAX_LINES),
    folded: folded.slice(0, MAX_LINES), foldedCount: folded.length };
}
function tableBody(head: readonly string[], cells: readonly (readonly string[])[], kicks?: readonly (string | undefined)[], claudes?: readonly (string | undefined)[]): Body {
  const rows = cells.slice(0, MAX_TABLE_ROWS).map((c, i): TableRow => ({ cells: c, kick: kicks?.[i] ?? "", claude: claudes?.[i] ?? "" }));
  return { kind: "table", head, rows, kicks: kicks !== undefined, claudes: claudes !== undefined };
}
function body(p: Panel, r: Result): Body {
  const v = p.view;
  if (v.kind === "text") return textBody(r, v.quiet);
  if (v.kind === "obligations") return { kind: "obligations", m: obligationsModel(r.json) };
  if (v.kind === "json-table") {
    const rows = v.rows(r.json);
    return tableBody(v.columns.map((c) => c.label), rows.map((row) => v.columns.map((c) => c.get(row))), v.kick ? rows.map(v.kick) : undefined, v.claude ? rows.map(v.claude) : undefined);
  }
  const rows = r.text.split("\n").filter((l) => l.startsWith("|")).map((l) => l.split("|").slice(1, -1).map((c) => c.trim().replace(/`/g, "")));
  return tableBody(v.columns.map((c) => c.label), rows.map((cells) => v.columns.map((c) => cells[c.col] ?? "")));
}

/** A panel's one-line headline: running, unavailable, its own headline, or how its command exited. */
export function headline(p: Panel, st: PanelState): string {
  const r = st.result;
  if (!r) return "running";
  if (r.status === "unavailable") return "unavailable";
  const h = p.headline?.({ text: r.text, json: r.json });
  return h ?? (r.status === "ok" ? "ran ok" : `exit ${String(r.exit)}`);
}
const tone = (st: PanelState) => (!st.result ? "idle" : st.result.status === "ok" ? "ok" : st.result.status === "problem" ? "crit" : "warn");
const clock = (t: number) => new Date(t).toLocaleTimeString("sv-SE", { hour: "2-digit", minute: "2-digit" });
const displayHint = (p: Panel, st: PanelState) => (st.result ? `${st.result.status === "ok" ? "" : `${st.result.status} · `}at ${clock(st.result.ranAt)}` : "");

/** The tile's model. */
export function tileView(p: Panel, st: PanelState): TileView {
  return { id: p.id, title: p.title, tone: tone(st), value: headline(p, st), ctx: st.result?.status === "unavailable" ? st.result.reason : displayHint(p, st) };
}
/** The panel section's model. */
export function panelView(p: Panel, st: PanelState, root: string, home: string): PanelView {
  const r = st.result;
  const status = !r ? "running…" : r.status === "unavailable" ? `unavailable: ${r.reason}` : null;
  return {
    id: p.id, tab: p.tab, tone: tone(st), title: p.title, chip: headline(p, st) + (st.running && r ? " · refreshing" : ""), cmd: displayCmd(p, root, home),
    ran: r ? { iso: new Date(r.ranAt).toISOString(), local: stamp(r.ranAt), after: ` · ${String(r.ms)} ms${r.exit === null ? "" : ` · exit ${String(r.exit)}`}` } : null,
    note: p.note ?? "", status, body: status === null && r ? body(p, r) : null,
  };
}

/** One tile of the strip, as HTML. */
export function tileHtml(p: Panel, st: PanelState): string { return html(Tile, { v: tileView(p, st) }); }
/** One panel section, as HTML. */
export function panelHtml(p: Panel, st: PanelState, root: string, home: string): string { return html(PanelSection, { v: panelView(p, st, root, home) }); }

/** What the whole page is drawn from. */
export interface PageInput {
  readonly panels: readonly Panel[]; readonly states: ReadonlyMap<string, PanelState>; readonly root: string; readonly home: string;
  readonly nonce: string; readonly host: string; readonly mode: string;
}
/** The whole page. The shell is fixed text; the nonce is the server's random base64, so it needs no escaping, and everything else is Svelte's. */
export function pageHtml(input: PageInput): string {
  const { panels, states, root, home, nonce, host, mode } = input;
  const st = (p: Panel) => states.get(p.id) ?? { running: true };
  const main = html(PageMain, { host, mode, tabs: TABS, tiles: panels.map((p) => tileView(p, st(p))), panels: panels.map((p) => panelView(p, st(p), root, home)) });
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">` +
    `<meta name="referrer" content="no-referrer"><title>Harbor console</title><style nonce="${nonce}">${CSS}</style></head><body>` +
    main + `<script nonce="${nonce}">${JS}</script></body></html>`;
}

const JS = `(()=>{
const $=(s,r=document)=>r.querySelector(s), $$=(s,r=document)=>[...r.querySelectorAll(s)];
history.replaceState(null,"",location.pathname);
const tab=id=>{$$("[data-tab]").forEach(e=>e.hidden=e.dataset.tab!==id);$$("[data-tab-btn]").forEach(b=>b.setAttribute("aria-pressed",String(b.dataset.tabBtn===id)))};
$$("[data-tab-btn]").forEach(b=>b.addEventListener("click",()=>tab(b.dataset.tabBtn)));
const reveal=()=>{const p=location.hash.length>1?document.getElementById(location.hash.slice(1)):null;if(p&&p.dataset.tab){tab(p.dataset.tab);p.scrollIntoView({block:"start"});p.focus({preventScroll:true})}};
window.addEventListener("hashchange",reveal);
if($("[data-tab-btn]"))tab($("[data-tab-btn]").dataset.tabBtn);
let grp="none";
const applyGrp=()=>{$$("[data-view]").forEach(e=>e.hidden=e.dataset.view!==grp);$$("[data-group-btn]").forEach(b=>b.setAttribute("aria-pressed",String(b.dataset.groupBtn===grp)))};
const swap=(id,k,html)=>{const e=document.getElementById(k+"-"+id);if(!e)return;const h=e.hidden,a=document.activeElement;const had=a&&e.contains(a)?(a.dataset.run?"[data-run]":a.dataset.kick?'[data-kick="'+CSS.escape(a.dataset.kick)+'"]':null):null;e.outerHTML=html;const n=document.getElementById(k+"-"+id);if(n&&k==="p")n.hidden=h;if(n&&had){const f=n.querySelector(had);if(f)f.focus()}applyGrp()};
const es=new EventSource("/events");
es.addEventListener("panel",e=>{const d=JSON.parse(e.data);swap(d.id,"p",d.panel);swap(d.id,"t",d.tile)});
document.addEventListener("click",e=>{const g=e.target.closest("[data-group-btn]");if(g){grp=g.dataset.groupBtn;applyGrp();return}
const c=e.target.closest("[data-claude]");if(c){c.disabled=true;c.textContent="opening…";fetch("/claude",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({dir:c.dataset.claude})}).then(r=>{c.textContent=r.ok?"opened":"refused";c.disabled=false}).catch(()=>{c.textContent="failed";c.disabled=false});return}
const k=e.target.closest("[data-kick]");if(k){k.disabled=true;k.textContent="starting…";fetch("/kick",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({label:k.dataset.kick})}).then(r=>{k.textContent=r.ok?"started":"refused"}).catch(()=>{k.textContent="failed"});return}
const b=e.target.closest("[data-run]");if(!b)return;
fetch("/run",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({id:b.dataset.run})})});
})();`;

export const CSS = `
:root{color-scheme:dark light;--background:#161821;--foreground:#F5F5F5;--card:rgba(255,255,255,.03);--muted:#1d1f2a;--muted-foreground:#a8a8a8;
--border:rgba(255,255,255,.08);--border-strong:#656b7c;--primary:#74fa90;--surface-card-opaque:color-mix(in srgb,var(--background) 97%,white);
--status-warning-fg:#fbbf24;--status-danger-fg:#f87171;--status-warning-bg:rgba(245,158,11,.1);--status-danger-bg:rgba(239,68,68,.1);
--font-sans:ui-sans-serif,system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;--font-mono:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;
--text-caption:11px;--text-xs:12px;--text-sm:13px;--text-base:14px;--text-kpi:22px}
@media (prefers-color-scheme:light){:root{--background:#FAFAFA;--foreground:#0D0D0D;--card:#FFFFFF;--muted:#F3F4F6;--muted-foreground:#5A6472;
--border:#E5E7EB;--border-strong:#868e9c;--primary:#0b7a33;--surface-card-opaque:#FFFFFF;--status-warning-fg:#b45309;--status-danger-fg:#b91c1c;--status-warning-bg:rgba(245,158,11,.1);--status-danger-bg:rgba(239,68,68,.08)}}
*{box-sizing:border-box}:focus-visible{outline:2px solid var(--primary);outline-offset:2px}::placeholder{color:var(--muted-foreground)}body{margin:0;background:var(--background);color:var(--foreground);font:var(--text-base)/1.45 var(--font-sans)}
main{max-width:1600px;margin:0 auto;padding:16px}@media (min-width:768px){main{padding:24px}}
h1{font-size:18px;margin:0 0 16px;font-weight:600}h2{font-size:var(--text-base);margin:0;font-weight:600;flex:1}
.muted{color:var(--muted-foreground);font-weight:400;font-size:var(--text-xs)}
.strip{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:0;background:var(--surface-card-opaque);border:1px solid var(--border);border-radius:10px;overflow:hidden;margin-bottom:16px}
.tile{background:var(--surface-card-opaque);box-shadow:inset -1px -1px 0 var(--border);padding:10px 12px;display:flex;flex-direction:column;gap:2px;min-width:0;color:inherit;text-decoration:none;position:relative}
.tile:hover .label,.tile:focus-visible .label{color:var(--primary)}.tile:focus-visible{outline:2px solid var(--primary);outline-offset:-2px}
.label{font-size:var(--text-caption);text-transform:uppercase;letter-spacing:.06em;color:var(--muted-foreground)}
.value{font-size:20px;line-height:1.2;font-weight:600;font-variant-numeric:tabular-nums;color:var(--foreground);overflow:hidden;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow-wrap:anywhere}
.ctx{font-size:var(--text-caption);color:var(--muted-foreground);overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-height:1.45em}
.tile[data-tone=idle]::after{content:"";position:absolute;top:12px;right:12px;width:7px;height:7px;border-radius:50%;border:1px solid var(--muted-foreground)}
.tile[data-tone=warn]::after,.tile[data-tone=crit]::after{content:"";position:absolute;top:12px;right:12px;width:7px;height:7px;border-radius:50%}
.tile[data-tone=warn]::after{background:var(--status-warning-fg)}.tile[data-tone=crit]::after{background:var(--status-danger-fg)}
nav{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:12px}nav button{background:var(--card);color:var(--muted-foreground);border:1px solid var(--border-strong);border-radius:8px;padding:6px 12px;font:inherit;font-size:var(--text-sm);cursor:pointer;min-height:28px}
nav button[aria-pressed=true]{color:var(--foreground);background:var(--muted)}
nav .navlink{color:var(--muted-foreground);border:1px solid var(--border-strong);border-radius:8px;padding:6px 12px;font-size:var(--text-sm);text-decoration:none;margin-left:auto}nav .navlink:hover{color:var(--primary)}
#panels{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,560px),1fr));gap:12px;align-items:stretch;overflow-anchor:auto}
.panel{background:var(--card);border:1px solid var(--border);border-radius:10px;padding:12px;min-width:0}.panel[hidden]{display:none}
.panel header{display:flex;align-items:center;gap:8px}
.chip{font-size:var(--text-caption);color:var(--muted-foreground);border:1px solid var(--border);border-radius:999px;padding:1px 8px;max-width:50%;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.chip[data-tone=warn]{color:var(--status-warning-fg);background:var(--status-warning-bg)}.chip[data-tone=crit]{color:var(--status-danger-fg);background:var(--status-danger-bg)}
.ghost{white-space:nowrap;background:none;border:1px solid transparent;color:var(--muted-foreground);font:inherit;font-size:var(--text-caption);cursor:pointer;border-radius:6px;padding:4px 8px;min-height:28px}
.ghost:hover,.ghost:focus-visible{color:var(--primary);border-color:var(--border)}
.src{display:flex;flex-wrap:wrap;gap:4px 12px;margin:6px 0 8px;font-size:var(--text-caption);color:var(--muted-foreground)}
code,pre{font-family:var(--font-mono);font-size:var(--text-xs)}code{color:var(--foreground);overflow-wrap:anywhere}
.note{margin:0 0 8px;font-size:var(--text-xs);color:var(--muted-foreground)}
.status{margin:0;font-size:var(--text-sm);color:var(--muted-foreground)}.status[data-tone=warn]{color:var(--status-warning-fg)}
pre{margin:0;white-space:pre-wrap;overflow-wrap:anywhere;max-height:420px;overflow:auto;color:var(--muted-foreground)}
pre .bad{color:var(--status-danger-fg)}pre .warn{color:var(--status-warning-fg)}
details{margin-top:6px;font-size:var(--text-xs);color:var(--muted-foreground)}summary{cursor:pointer;min-height:24px}
.scroll{overflow:auto;max-height:420px}table{border-collapse:collapse;width:100%;font-size:var(--text-sm)}
th{position:sticky;top:0;background:var(--surface-card-opaque);text-align:left;font-size:var(--text-caption);text-transform:uppercase;letter-spacing:.06em;color:var(--muted-foreground);font-weight:500;padding:6px 8px}
td:first-child{white-space:nowrap}td{padding:6px 8px;border-top:1px solid var(--border);overflow-wrap:break-word;vertical-align:top}
.badge{font-size:var(--text-caption);text-transform:uppercase;letter-spacing:.06em;border:1px solid var(--border);border-radius:999px;padding:0 6px;margin-right:4px;color:var(--primary)}
.badge[data-kind=overdue]{color:var(--status-danger-fg);background:var(--status-danger-bg)}
.groupnav{display:flex;gap:4px;margin:8px 0}.groupnav .ghost[aria-pressed=true]{color:var(--foreground);border-color:var(--border)}
h3{font-size:var(--text-sm);margin:12px 0 4px;font-weight:600}
.sources{list-style:none;margin:0 0 8px;padding:0;font-size:var(--text-xs);color:var(--muted-foreground)}.sources li[data-tone=warn]{color:var(--status-warning-fg)}
td.age,td.nw{white-space:nowrap}.panel[data-tab=obligations],.panel[data-tab=monitoring],.panel[data-tab=schedules]{grid-column:1/-1}a{color:var(--primary)}
.sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}
.foot{margin-top:16px;font-size:var(--text-caption);color:var(--muted-foreground)}
@media (max-width:480px){.tile{padding:8px 10px}.value{font-size:16px}.ctx{display:none}h1 .muted{display:block}}
`;
