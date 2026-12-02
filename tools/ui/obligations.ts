// The Obligations tab (harbor#1053): what is unfinished on the box, new first, then overdue, then oldest.
// Its ONLY input is `sh <root>/bin/status-obligations.sh show --json` (the output of `harbor status obligations --json`, contracts/cli.md),
// run from the console's own checkout and never through a PATH-resolved `harbor`. Every string in it is attacker-influenced text
// from hooks, so each one is clipped here and reaches the page only as Svelte text (obligations-body.svelte). Nothing here runs a command or touches a file.
import { at, isObj, str, type Obj } from "./json.ts";

const ACTIVE = new Set(["open", "overdue"]);
const MAX_ROWS = 200;
const MAX_CLOSED = 50;
const MAX_SOURCES = 50;
const MAX_STR = 200;                      // one field; rows x groupings multiply it, so it is the page-size bound
const MAX_LINK = 2048;
/** The command's whole output, checked before it is parsed. */
export const OB_MAX_BYTES = 8 * 1024 * 1024;
/** The groupings the tab offers, the first shown by default. */
export const GROUPS = [{ id: "none", title: "flat" }, { id: "repo", title: "repo" }, { id: "kind", title: "kind" }, { id: "owner", title: "owner" }] as const;
/** A grouping's id. */
export type GroupId = (typeof GROUPS)[number]["id"];

// What the previous page view saw, kept in this server's memory: nothing is written, so there is no state to leak or corrupt.
// A page load is a view; a re-run pushed over SSE re-renders against the SAME baseline, so rows do not stop being new mid-view.
/** The view baseline: the ids the previous view listed, and when. */
export const views: { base: Set<string> | null; baseAt: number | null; last: { ids: Set<string>; at: number } | null } = { base: null, baseAt: null, last: null };

/** "" when json is the frozen shape, else why it is not. A wrong shape is unavailable, never an empty list. */
export function shapeProblem(json: unknown): string {
  if (!isObj(json)) return "output is not a JSON object";
  if (!Array.isArray(json["obligations"])) return "output has no obligations list";
  if (!isObj(json["sources"])) return "output has no sources map";
  return "";
}
const listOf = (json: unknown, key: string): Obj[] => { const v = at(json, key); return Array.isArray(v) ? v.filter(isObj) : []; };
const rowsOf = (json: unknown): Obj[] => listOf(json, "obligations");
const idOf = (r: Obj) => str(r, "id") ?? "";
const stateOf = (r: Obj) => str(r, "state") ?? "";
const sourcesOf = (json: unknown): [string, unknown][] => { const s = at(json, "sources"); return isObj(s) ? Object.entries(s) : []; };

/** Called once per page view, after the sources have run. A result that did not answer leaves the baseline alone, so an outage
 * is never read as "everything was closed", which would make every row new when the source came back. */
export function beginView(json: unknown, now = Date.now()): void {
  if (shapeProblem(json)) return;
  views.base = views.last ? views.last.ids : null;
  views.baseAt = views.last ? views.last.at : null;
  views.last = { ids: new Set(rowsOf(json).map(idOf).filter(Boolean)), at: now };
}

/** The one place an href is decided. https only, then parsed and re-serialised, so what is rendered is what was parsed.
 * javascript:, data:, http:, scheme-relative and relative links all come back "". */
export function safeLink(link: unknown): string {
  if (typeof link !== "string" || link.length > MAX_LINK || !link.startsWith("https://")) return ""; // guard:link
  try { return new URL(link).href; } catch { return ""; }
}

const clip = (s: string) => (s.length > MAX_STR ? s.slice(0, MAX_STR) + "…" : s);
const text = (v: unknown) => (typeof v === "string" && v.trim() !== "" ? clip(v) : "unknown");
/** An age in seconds as the tab prints it: 42s, 7m, 5h, 3d, or "age unknown". */
export function ageText(s: unknown): string {
  if (typeof s !== "number" || !Number.isFinite(s) || s < 0) return "age unknown";
  if (s < 90) return `${String(Math.round(s))}s`;
  if (s < 5400) return `${String(Math.floor(s / 60))}m`;
  if (s < 172800) return `${String(Math.floor(s / 3600))}h`;
  return `${String(Math.floor(s / 86400))}d`;
}

interface Live { readonly r: Obj; readonly isNew: boolean; readonly overdue: boolean; readonly age: number }
function classify(json: unknown): { live: Live[]; done: Obj[]; other: number } {
  const all = rowsOf(json);
  const base = views.base;
  const live = all.filter((r) => ACTIVE.has(stateOf(r))).map((r): Live => ({
    r, isNew: base !== null && !base.has(idOf(r)), overdue: stateOf(r) === "overdue", age: typeof r["age_s"] === "number" && Number.isFinite(r["age_s"]) ? r["age_s"] : -1,
  }));
  live.sort((a, b) => Number(b.isNew) - Number(a.isNew) || Number(b.overdue) - Number(a.overdue) || b.age - a.age); // new, then overdue, then oldest
  const done = all.filter((r) => stateOf(r) === "closed" || stateOf(r) === "abandoned");
  return { live, done, other: all.length - live.length - done.length };
}

/** The tile's one line: yours, listed, overdue, new, and any source that did not answer. */
export function headline(json: unknown): string {
  if (shapeProblem(json)) return "unavailable";
  const { live } = classify(json);
  const down = sourcesOf(json).filter(([, s]) => !isObj(s) || s["ok"] !== true).length;
  const yours = live.filter((x) => isYours(x.r)).length;
  const parts = [...(yours ? [`${String(yours)} yours`] : []), live.length > 0 ? `${String(live.length)} listed` : down === 0 ? "none open" : "none listed"];
  const od = live.filter((x) => x.overdue).length, nw = live.filter((x) => x.isNew).length;
  if (od) parts.push(`${String(od)} overdue`);
  if (nw) parts.push(`${String(nw)} new`);
  if (down) parts.push(`${String(down)} source${down === 1 ? "" : "s"} down`); // a listed count beside a dead source is not "all clear"
  return parts.join(" · ");
}

// Your turn (harbor#737): what waits on the operator, by the statusline's YOU rule in status-obligations.sh (operator-owned
// intents and approvals, open or overdue), oldest first. An approval's command is built only from a link that parses as a
// GitHub PR, every part shape-checked, so a row's text never reaches a command. It is shown, never run.
const PR_LINK = /^https:\/\/github\.com\/([A-Za-z0-9_.-]{1,100})\/([A-Za-z0-9_.-]{1,100})\/pull\/([1-9][0-9]{0,8})$/;
const isYours = (r: Obj) => r["owner"] === "operator" && (r["kind"] === "intent" || r["kind"] === "approval");
/** The terminal commands that act on an approval row, or "" when the row is not an approval of a parseable PR. */
export function approvalCommand(r: Obj): string {
  if (r["kind"] !== "approval") return "";
  const m = PR_LINK.exec(safeLink(r["link"]));
  if (!m) return "";
  const pr = `${m[3] ?? ""} -R ${m[1] ?? ""}/${m[2] ?? ""}`;
  return `gh pr review ${pr} --approve && gh pr merge ${pr} --merge --auto`;
}

/** One open row as the tab prints it: every string clipped, the link already decided. */
export interface ObRow {
  readonly isNew: boolean; readonly overdue: boolean; readonly state: string; readonly age: string; readonly title: string;
  readonly subject: string; readonly href: string; readonly repo: string; readonly kind: string; readonly owner: string; readonly deadline: string;
}
/** A Your turn row: an open row and the command it needs, "" when it has none. */
export interface YourRow extends ObRow { readonly cmd: string }
/** One heading's rows; the flat grouping has one group and no key. */
export interface ObGroup { readonly key: string | null; readonly rows: readonly ObRow[] }
/** One closed or abandoned row. */
export interface ClosedRow { readonly state: string; readonly title: string; readonly subject: string; readonly href: string; readonly repo: string; readonly closedBy: string; readonly closedTs: string }
/** One source the command consulted. */
export interface ObSource { readonly name: string; readonly ok: boolean; readonly reason: string; readonly when: string }
/** Everything the Obligations panel prints, decided here; obligations-body.svelte only lays it out. */
export interface ObModel {
  readonly generated: string;
  readonly since: { readonly iso: string; readonly local: string } | null;
  readonly sources: readonly ObSource[]; readonly sourcesMore: number; readonly noSources: boolean; readonly anyDown: boolean;
  readonly yours: readonly YourRow[]; readonly yoursTotal: number; readonly maxRows: number;
  readonly liveTotal: number;
  readonly views: readonly { readonly id: GroupId; readonly title: string; readonly groups: readonly ObGroup[] }[];
  readonly closed: readonly ClosedRow[]; readonly closedTotal: number; readonly other: number;
  readonly proposals: readonly { readonly title: string; readonly obligation: string }[];
}

const obRow = (x: Live): ObRow => {
  const r = x.r;
  const deadline = r["deadline_ts"];
  return { isNew: x.isNew, overdue: x.overdue, state: text(r["state"]), age: ageText(r["age_s"]), title: text(r["title"]), subject: text(r["subject"]), href: safeLink(r["link"]),
    repo: text(r["repo"]), kind: text(r["kind"]), owner: text(r["owner"]), deadline: clip(typeof deadline === "string" && deadline ? deadline : "none") };
};
const groupKey = (x: Live, by: Exclude<GroupId, "none">) => text(x.r[by]);
function groupsOf(live: Live[], by: GroupId): ObGroup[] {
  if (live.length === 0) return [];
  if (by === "none") return [{ key: null, rows: live.slice(0, MAX_ROWS).map(obRow) }];
  const groups = new Map<string, Live[]>();
  for (const x of live.slice(0, MAX_ROWS)) { const k = groupKey(x, by); const g = groups.get(k); if (g) g.push(x); else groups.set(k, [x]); }
  // Groups carrying something new or overdue come first, so the delta is not buried under a quiet repo's name. `live` is already
  // sorted new, then overdue, then oldest, so a Map's insertion order is that order: a re-sort of the groups changed nothing (its mutant survived).
  return [...groups].map(([key, rows]) => ({ key, rows: rows.map(obRow) }));
}
function sourcesModel(json: unknown): ObSource[] {
  const okOf = (s: unknown) => isObj(s) && s["ok"] === true;
  const entries = sourcesOf(json).sort((a, b) => Number(okOf(a[1])) - Number(okOf(b[1]))); // the ones that did not answer first, so the cap never hides them
  return entries.slice(0, MAX_SOURCES).map(([name, s]) => {
    const ok = isObj(s) && s["ok"] === true;
    const why = str(s, "reason");
    const ts = str(s, "ts");
    return { name: clip(name), ok, reason: clip(why?.trim() ? why : "no reason given"), when: ts ? clip(ts) : "" };
  });
}

/** The Obligations panel's model, against the current view baseline. */
export function obligationsModel(json: unknown): ObModel {
  const { live, done, other } = classify(json);
  const mine = live.filter((x) => isYours(x.r)).sort((a, b) => b.age - a.age);
  const sources = sourcesOf(json);
  return {
    generated: text(at(json, "generated_ts")),
    since: views.baseAt === null ? null : { iso: new Date(views.baseAt).toISOString(), local: new Date(views.baseAt).toLocaleString("sv-SE") },
    sources: sourcesModel(json), sourcesMore: Math.max(0, sources.length - MAX_SOURCES), noSources: sources.length === 0,
    anyDown: sources.some(([, s]) => !isObj(s) || s["ok"] !== true),
    yours: mine.slice(0, MAX_ROWS).map((x) => ({ ...obRow(x), cmd: approvalCommand(x.r) })), yoursTotal: mine.length, maxRows: MAX_ROWS,
    liveTotal: live.length,
    views: GROUPS.map((g) => ({ id: g.id, title: g.title, groups: groupsOf(live, g.id) })),
    closed: done.slice(0, MAX_CLOSED).map((r) => ({ state: text(r["state"]), title: text(r["title"]), subject: text(r["subject"]), href: safeLink(r["link"]),
      repo: text(r["repo"]), closedBy: text(r["closed_by"]), closedTs: text(r["closed_ts"]) })),
    closedTotal: done.length, other,
    proposals: listOf(json, "proposals").slice(0, MAX_ROWS).map((p) => ({ title: text(p["title"]), obligation: text(p["obligation_id"]) })),
  };
}
