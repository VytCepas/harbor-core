// data-view.ts (harbor#1661) — the Data pages' models and HTML: the sources, a source's tables, one table a page at a time.
// Every href is built here from names a source listed, each encoded; Svelte escapes the rest. The pages carry no script:
// sorting and paging are links, the filter is a GET form, so the page needs no client code at all.
import { render } from "svelte/server";
import DataPage from "./data-page.svelte";
import { PAGE_ROWS, type Listing, type Paged, type Query, type Register, type Source, type TablePage } from "./data.ts";
import { CSS } from "./render.ts";

/** A link in the breadcrumb. */
export interface Crumb { readonly label: string; readonly href: string }
/** A column header: its name, the link that sorts by it, and how it is sorted now ("" when not). */
export interface ColumnView { readonly name: string; readonly href: string; readonly sorted: "" | "asc" | "desc" }
/** What a Data page shows under its breadcrumb. */
export type DataBody =
  | { readonly kind: "sources"; readonly file: string; readonly problems: readonly string[];
      readonly sources: readonly { readonly id: string; readonly kind: string; readonly path: string; readonly note: string; readonly href: string }[] }
  | { readonly kind: "tables"; readonly id: string; readonly path: string; readonly error: string; readonly tables: readonly { readonly name: string; readonly href: string }[] }
  | { readonly kind: "table"; readonly id: string; readonly table: string; readonly action: string; readonly filter: string; readonly sort: string; readonly dir: string;
      readonly columns: readonly ColumnView[]; readonly rows: readonly (readonly string[])[]; readonly shown: string; readonly prev: string; readonly next: string;
      readonly clear: string }
  | { readonly kind: "error"; readonly message: string };
/** Everything a Data page prints. */
export interface DataView { readonly host: string; readonly mode: string; readonly crumbs: readonly Crumb[]; readonly body: DataBody }

const enc = encodeURIComponent;
/** The URL of a source, or of one of its tables. */
export const dataHref = (id?: string, table?: string) => `/data${id === undefined ? "" : `/${enc(id)}`}${table === undefined ? "" : `/${enc(table)}`}`;
/** A table URL with only the parts of the query that differ from the default. */
export function tableHref(id: string, table: string, q: Query): string {
  const p = new URLSearchParams();
  if (q.filter) p.set("q", q.filter);
  if (q.sort) p.set("sort", q.sort);
  if (q.sort && q.desc) p.set("dir", "desc");
  if (q.page > 0) p.set("page", String(q.page));
  const s = p.toString();
  return dataHref(id, table) + (s ? `?${s}` : "");
}
const home: Crumb = { label: "Console", href: "/" };
const data: Crumb = { label: "Data", href: dataHref() };

/** The list of registered sources. */
export function sourcesView(reg: Register): DataBody {
  return { kind: "sources", file: reg.file, problems: reg.problems,
    sources: reg.sources.map((s) => ({ id: s.id, kind: s.kind, path: s.path, note: s.note, href: dataHref(s.id) })) };
}
/** One source's tables, or why it could not list them. */
export function tablesView(s: Source, listing: Listing): DataBody {
  return "error" in listing
    ? { kind: "tables", id: s.id, path: s.path, error: listing.error, tables: [] }
    : { kind: "tables", id: s.id, path: s.path, error: "", tables: listing.tables.map((t) => ({ name: t, href: dataHref(s.id, t) })) };
}
/** One page of a table: headers that sort, rows, the range shown and the links either side. */
export function tableView(id: string, table: string, p: TablePage): DataBody {
  const q = p.query;
  const columns = p.columns.map((name): ColumnView => {
    const sorted = q.sort === name ? (q.desc ? "desc" : "asc") : "";
    return { name, sorted, href: tableHref(id, table, { ...q, page: 0, sort: name, desc: sorted === "asc" }) };
  });
  const first = p.total === 0 ? 0 : p.page * PAGE_ROWS + 1;
  const last = p.page * PAGE_ROWS + p.rows.length;
  return {
    kind: "table", id, table, action: dataHref(id, table), filter: q.filter, sort: q.sort, dir: q.sort && q.desc ? "desc" : "",
    columns, rows: p.rows, shown: `${String(first)}–${String(last)} of ${String(p.total)}${p.more ? "+" : ""}${q.filter ? " matching" : ""}`,
    prev: p.page > 0 ? tableHref(id, table, { ...q, page: p.page - 1 }) : "",
    next: p.page < p.pages - 1 ? tableHref(id, table, { ...q, page: p.page + 1 }) : "",
    clear: q.filter ? tableHref(id, table, { ...q, filter: "", page: 0 }) : "",
  };
}
/** The page for a table request: its rows, or the error in words. */
export function pagedView(id: string, table: string, paged: Paged): DataBody {
  return "error" in paged ? { kind: "error", message: paged.error } : tableView(id, table, paged.page);
}
/** The breadcrumb for a source and table, each part a link but the last. */
export function crumbsOf(id?: string, table?: string): Crumb[] {
  const c = [home, data];
  if (id !== undefined) c.push({ label: id, href: dataHref(id) });
  if (id !== undefined && table !== undefined) c.push({ label: table, href: dataHref(id, table) });
  return c;
}

const MARKERS = /<!--[[\]!\d-]*-->/g; // as render.ts: the page never hydrates
const DATA_CSS = `
.crumbs{display:flex;flex-wrap:wrap;gap:6px;margin:0 0 12px;font-size:var(--text-sm);color:var(--muted-foreground)}.crumbs a{text-decoration:none}
.datatable{background:var(--card);border:1px solid var(--border);border-radius:10px;padding:12px}
.datatable .scroll{max-height:calc(100vh - 220px)}th a{color:inherit;text-decoration:none;white-space:nowrap}th a:hover,th[aria-sort] a{color:var(--primary)}
.bar{display:flex;flex-wrap:wrap;align-items:center;gap:8px;margin-bottom:8px;font-size:var(--text-xs);color:var(--muted-foreground)}
.bar input{font:inherit;font-size:var(--text-sm);background:var(--background);color:var(--foreground);border:1px solid var(--border-strong);border-radius:6px;padding:4px 8px;min-width:220px}
.bar button,.pager a{font:inherit;font-size:var(--text-xs);background:var(--card);color:var(--foreground);border:1px solid var(--border-strong);border-radius:6px;padding:4px 10px;text-decoration:none;cursor:pointer}
.pager{display:flex;gap:8px;align-items:center;margin-left:auto}ul.list{list-style:none;margin:0;padding:0;display:grid;gap:6px}
ul.list li{background:var(--card);border:1px solid var(--border);border-radius:8px;padding:8px 12px;overflow-wrap:anywhere;min-width:0}
ul.list .badge{color:var(--muted-foreground)}.pager.bottom{justify-content:flex-end;margin:8px 0 0}.datatable .status{margin-top:8px}
`;
/** The whole Data page: the console's shell and styles, no script. */
export function dataHtml(v: DataView, nonce: string): string {
  const main = render(DataPage, { props: { v } }).body.replace(MARKERS, "");
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">` +
    `<meta name="referrer" content="no-referrer"><title>Harbor data</title><style nonce="${nonce}">${CSS}${DATA_CSS}</style></head><body>${main}</body></html>`;
}
