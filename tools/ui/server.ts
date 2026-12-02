// `harbor ui` (harbor#738): a localhost console of Harbor's live state. One Bun.serve; the page is Svelte rendered here (render.ts). It reads, and it
// writes two things: Run now starts an installed, loaded launchd job that the Schedules tab listed (POST /kick, guard:kick),
// and Open Claude here opens a Terminal running claude in a repo the Fleet panel listed (POST /claude, guard:claude).
// Each has an off switch (HARBOR_STATUS_CONSOLE_RUN_NOW=0, HARBOR_STATUS_CONSOLE_OPEN_CLAUDE=0) and leaves a line and a bus event.
// /data shows the SQLite, CSV and Excel files the operator registered (harbor#1661, data.ts), read only; --data-source lands there.
//   bun --preload tools/ui/svelte-plugin.ts tools/ui/server.ts [--port N] [--idle SECS] [--wait SECS] [--min-age SECS] [--timeout SECS] [--open]
//                                                              [--data-source ID [--data-table NAME] | --data-file PATH]
// Security: loopback only, a Host and Origin check, a single-use launch code swapped for a session cookie, and a table of commands it may run (sources.ts).
// Each guard line carries a `// guard:<name>` mark; a console suite (guards, panels, lifecycle or unit .test.sh) deletes each in turn and goes red.
import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { homedir } from "node:os";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { loadRegister, pageOf, queryOf, sessionSource, tablesOf, withSession, type Register, type Source } from "./data.ts";
import { crumbsOf, dataHref, dataHtml, pagedView, sourcesView, tablesView, type DataView } from "./data-view.ts";
import { at } from "./json.ts";
import { beginView } from "./obligations.ts";
import { headline, pageHtml, panelHtml, tileHtml, type PanelState } from "./render.ts";
import { killLive, kickJob, makePanels, openClaude, runPanel, type ActionResult, type Actions, type Panel, type Result } from "./sources.ts";
import { SHEETS } from "./sheets.ts";

const VALUE_FLAGS = ["--port", "--idle", "--wait", "--min-age", "--timeout"];
const NAME_FLAGS = ["--data-source", "--data-table", "--data-file"];
const isNumber = (s: string) => { const [whole = "", frac, more] = s.split("."); return more === undefined && /^\d+$/.test(whole) && (frac === undefined || /^\d+$/.test(frac)); }; // 3 or 2.5
for (let i = 2; i < process.argv.length; i++) {
  const a = process.argv[i] ?? "";
  if (VALUE_FLAGS.includes(a)) { if (!isNumber(process.argv[++i] ?? "")) { console.error(`harbor ui: ${a} needs a number`); process.exit(2); } }
  else if (NAME_FLAGS.includes(a)) i++;
  else if (a !== "--open") { console.error(`harbor ui: unknown argument ${a} (--port N, --idle SECS, --wait SECS, --min-age SECS, --timeout SECS, --open, --data-source ID, --data-table NAME, --data-file PATH)`); process.exit(2); }
}
const arg = (name: string, dflt: string) => { const i = process.argv.indexOf(name); return i > 0 ? (process.argv[i + 1] ?? dflt) : dflt; };
const num = (name: string, dflt: number) => { const n = Number(arg(name, String(dflt))); return Number.isFinite(n) && n >= 0 ? n : dflt; };
const env = (name: string) => process.env[name];
const ROOT = resolve(env("HARBOR_STATUS_CONSOLE_ROOT") ?? resolve(dirname(fileURLToPath(import.meta.url)), "../.."));
const HOME = env("HOME") ?? homedir();
const CFG = env("CLAUDE_CONFIG_DIR") ?? `${HOME}/.claude`;
const IDLE_MS = Math.max(1, num("--idle", 1800)) * 1000;
const WAIT_MS = Math.min(100, num("--wait", 0.25)) * 1000; // below idleTimeout, or Bun drops the waiting request; the rest streams in
const MIN_AGE_MS = num("--min-age", 300) * 1000; // a page load re-runs only what is older than this
const CAP_MS = num("--timeout", 0) > 0 ? num("--timeout", 0) * 1000 : Infinity;
const CODE = randomBytes(32).toString("hex"); // in the URL, good for one exchange
let codeUsed = false;
let session: string | null = null; // the cookie's value: never the code
const ACTIONS: Actions = { runNow: env("HARBOR_STATUS_CONSOLE_RUN_NOW") !== "0", openClaude: env("HARBOR_STATUS_CONSOLE_OPEN_CLAUDE") !== "0" };
const ON = [ACTIONS.runNow ? "Run now" : "", ACTIONS.openClaude ? "Open Claude here" : ""].filter(Boolean);
const MODE = ON.length ? `read-only but for ${ON.join(" and ")}` : "read-only";
const PANELS = makePanels(ROOT, CFG, HOME, undefined, ACTIONS);
// The Data tab's register: the only files /data may open (harbor#1661).
const DATA_FILE = env("HARBOR_STATUS_CONSOLE_DATA") ?? `${HOME}/.config/harbor/ui-data.tsv`;
// A file `harbor ui data FILE` named: a source for this run only, beside the register's (it is the operator's own argument, never the wire's).
const SESSION: readonly Source[] = await (async () => {
  const path = arg("--data-file", "");
  if (!path) return [];
  const f = Bun.file(path);
  if (!(await f.exists())) { console.error(`harbor ui: ${path} does not exist`); process.exit(2); }
  const s = sessionSource(path, await f.slice(0, 16).bytes(), (await loadRegister(DATA_FILE, HOME)).sources.map((x) => x.id));
  if (typeof s === "string") { console.error(`harbor ui: ${s}`); process.exit(2); }
  return [s];
})();
const registry = async (): Promise<Register> => withSession(await loadRegister(DATA_FILE, HOME), SESSION);
// Where the launch link lands: /, the source and table `harbor ui data` asked for when the register names it, or the file it was given.
const LANDING = await (async () => {
  const file = SESSION[0];
  if (file) { const listed = await tablesOf(file, SHEETS); return dataHref(file.id, "tables" in listed && listed.tables.length === 1 ? listed.tables[0] : undefined); }
  const id = arg("--data-source", "");
  if (!process.argv.includes("--data-source")) return "/";
  const reg = await loadRegister(DATA_FILE, HOME);
  if (id && !reg.sources.some((s) => s.id === id)) {
    console.error(`harbor ui: no data source ${id} in ${DATA_FILE}; it has: ${reg.sources.map((s) => s.id).join(", ") || "none"}`);
    return dataHref();
  }
  const table = arg("--data-table", "");
  return id ? dataHref(id, table || undefined) : dataHref();
})();
const BY_ID = new Map<string, Panel>(PANELS.map((p) => [p.id, p]));
// The bus beside this checkout, not ROOT's: an action is recorded where every other harbor event is (contracts/event-kinds.tsv).
const BUS = resolve(dirname(fileURLToPath(import.meta.url)), "../../bin/event-bus.sh");
function record(kind: "ui.kick" | "ui.claude", subject: string, out: ActionResult) {
  console.log(`harbor ui: ${kind} ${subject} exit ${out.exit === null ? "none" : String(out.exit)}${out.reason ? ` (${out.reason})` : ""}`);
  try { Bun.spawn(["sh", BUS, "emit", kind, subject, "--src", "harbor-ui", "--data", JSON.stringify(out)], { stdin: "ignore", stdout: "ignore", stderr: "ignore" }); }
  catch { /* no sh: the line above is the record */ }
}

// ── the panel store: latest result per source, one run in flight per source ──
const states = new Map<string, PanelState>(PANELS.map((p) => [p.id, { running: false }]));
const inflight = new Map<string, Promise<void>>();
const subscribers = new Set<(chunk: string) => void>();
const stateOf = (p: Panel): PanelState => states.get(p.id) ?? { running: false };
const frag = (p: Panel) => ({ id: p.id, panel: panelHtml(p, stateOf(p), ROOT, HOME), tile: tileHtml(p, stateOf(p)) });
const panelEvent = (p: Panel) => `event: panel\ndata: ${JSON.stringify(frag(p))}\n\n`;
const push = (p: Panel) => { const m = panelEvent(p); for (const f of subscribers) f(m); };
function refresh(p: Panel): Promise<void> {
  const live = inflight.get(p.id); if (live) return live; // guard:inflight
  const prev = stateOf(p).result;
  states.set(p.id, prev ? { running: true, result: prev } : { running: true });
  const run = runPanel(p, ROOT, CAP_MS)
    .catch((e: unknown): Result => ({ status: "unavailable", reason: `could not run: ${String(e).slice(0, 120)}`, exit: null, text: "", ranAt: Date.now(), ms: 0 }))
    .then((result) => { states.set(p.id, { running: false, result }); push(p); })
    .finally(() => inflight.delete(p.id));
  inflight.set(p.id, run);
  return run;
}
const refreshAll = () => Promise.all(PANELS.map(refresh));

// ── the guards ──
const sha = (s: string) => createHash("sha256").update(s).digest();
const same = (given: string | null, want: string | null) => given !== null && want !== null && timingSafeEqual(sha(given), sha(want));
const cookieName = (port: number) => `harbor_ui_${String(port)}`;
function cookie(req: Request, name: string) {
  for (const part of (req.headers.get("cookie") ?? "").split(";")) {
    const [k, ...v] = part.trim().split("=");
    if (k === name) return v.join("=");
  }
  return null;
}
const FORBIDDEN = () => new Response("forbidden\n", { status: 403, headers: { "content-type": "text/plain", "cache-control": "no-store" } });
const noStore = { "cache-control": "no-store", "referrer-policy": "no-referrer", "x-content-type-options": "nosniff" }; // guard:referrer
const jsonResponse = (body: unknown, status = 200, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(body) + "\n", { status, headers: { ...headers, "content-type": "application/json" } });
const OFF = (what: string, flag: string) => jsonResponse({ error: `${what} is off (${flag}=0)` }, 403);

// A request is admitted when it comes from this page's own origin and carries the session, or is the one launch-code exchange.
interface Admitted { readonly url: URL; readonly exchange: boolean }
function fromThisPage(req: Request, port: number): Response | null {
  const hosts = [`127.0.0.1:${String(port)}`, `localhost:${String(port)}`];
  if (!hosts.includes(req.headers.get("host") ?? "")) return FORBIDDEN(); // guard:host
  const origin = req.headers.get("origin");
  if (origin !== null && !hosts.some((h) => origin === `http://${h}`)) return FORBIDDEN(); // guard:origin
  const sfs = req.headers.get("sec-fetch-site"); // a browser says who is asking; another localhost port is same-site, not same-origin
  if (sfs !== null && sfs !== "same-origin" && sfs !== "none") return FORBIDDEN(); // guard:fetchsite
  return null;
}
const isExchange = (req: Request, url: URL) => !codeUsed && url.pathname === "/" && req.method === "GET" && same(url.searchParams.get("token"), CODE);
function admit(req: Request, port: number): Response | Admitted {
  const refused = fromThisPage(req, port);
  if (refused) return refused;
  let url: URL;
  try { url = new URL(req.url); } catch { return FORBIDDEN(); }
  const hasSession = same(cookie(req, cookieName(port)), session);
  const exchange = !hasSession && isExchange(req, url);
  if (!hasSession && !exchange) return FORBIDDEN(); // guard:token
  return { url, exchange };
}

// A POST body is one small JSON object; only the one field a route reads is taken from it.
async function field(req: Request, key: string): Promise<Response | { readonly value: unknown }> {
  if (!(req.headers.get("content-type") ?? "").startsWith("application/json")) return new Response("expected application/json\n", { status: 415 });
  const raw = await req.text();
  if (raw.length > 1024) return new Response("body too large\n", { status: 413 });
  try { return { value: at(JSON.parse(raw) as unknown, key) }; } catch { return new Response("bad json\n", { status: 400 }); }
}
// What a table panel's last result offers its buttons for: the job labels (Run now) or the repo directories (Open Claude here).
function offered(id: "jobs" | "fleet", pick: "kick" | "claude"): string[] {
  const p = BY_ID.get(id);
  const v = p?.view;
  if (!p || v?.kind !== "json-table") return [];
  const f = pick === "kick" ? v.kick : v.claude;
  return f ? v.rows(stateOf(p).result?.json).map(f).filter((x): x is string => x !== undefined) : [];
}

// ── the routes ──
function exchangeCode(port: number): Response {
  codeUsed = true; // guard:once
  session = randomBytes(32).toString("hex");
  return new Response(null, { status: 303, headers: { ...noStore, location: LANDING, "set-cookie": `${cookieName(port)}=${session}; Path=/; HttpOnly; SameSite=Strict` } });
}
async function page(req: Request, port: number): Promise<Response> {
  const due = PANELS.filter((p) => { const r = stateOf(p).result; return !r || Date.now() - r.ranAt >= MIN_AGE_MS; });
  await Promise.race([Promise.all(due.map(refresh)), new Promise((r) => setTimeout(r, WAIT_MS))]);
  if (req.method === "GET") beginView(states.get("obligations")?.result?.json); // a page load is a view: what it shows as new is relative to the one before
  const nonce = randomBytes(16).toString("base64");
  const headers: Record<string, string> = {
    ...noStore, "content-type": "text/html; charset=utf-8",
    "content-security-policy": `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
  };
  return new Response(req.method === "HEAD" ? null : pageHtml({ panels: PANELS, states, root: ROOT, home: HOME, nonce, host: `127.0.0.1:${String(port)}`, mode: MODE }), { headers });
}
function events(): Response {
  let send: (c: string) => void = () => undefined;
  let beat: ReturnType<typeof setInterval> | undefined;
  const enc = new TextEncoder();
  const stream = new ReadableStream({
    start(c) {
      send = (m) => { try { c.enqueue(enc.encode(m)); } catch { /* the client went away */ } };
      subscribers.add(send);
      send(": connected\n\n");
      for (const p of PANELS) if (stateOf(p).result) send(panelEvent(p));
      beat = setInterval(() => { send(": beat\n\n"); }, 10_000);
    },
    cancel() { subscribers.delete(send); clearInterval(beat); },
  });
  return new Response(stream, { headers: { ...noStore, "content-type": "text/event-stream", connection: "keep-alive" } });
}
async function runRoute(req: Request): Promise<Response> {
  const body = await field(req, "id");
  if (body instanceof Response) return body;
  const id = body.value;
  const panel = typeof id === "string" ? BY_ID.get(id) : undefined; // guard:allowlist
  if (!panel) return jsonResponse({ error: "not in the allowlist" }, 403);
  await refresh(panel);
  return jsonResponse({ id: panel.id, headline: headline(panel, stateOf(panel)) }, 200, noStore);
}
async function kickRoute(req: Request): Promise<Response> {
  if (!ACTIONS.runNow) return OFF("Run now", "HARBOR_STATUS_CONSOLE_RUN_NOW"); // guard:run-now-off
  const body = await field(req, "label");
  if (body instanceof Response) return body;
  const label = body.value;
  const listed = typeof label === "string" && offered("jobs", "kick").includes(label); // guard:kick
  if (!listed) return jsonResponse({ error: "not a job the Schedules tab offers to run" }, 403);
  const out = await kickJob(label);
  record("ui.kick", label, out);
  const jobs = BY_ID.get("jobs");
  if (jobs) void refresh(jobs);
  return jsonResponse({ label, ...out }, out.exit === 0 ? 200 : 502, noStore);
}
async function claudeRoute(req: Request): Promise<Response> {
  if (!ACTIONS.openClaude) return OFF("Open Claude here", "HARBOR_STATUS_CONSOLE_OPEN_CLAUDE"); // guard:claude-off
  const body = await field(req, "dir");
  if (body instanceof Response) return body;
  const dir = body.value;
  const listed = typeof dir === "string" && offered("fleet", "claude").includes(dir); // guard:claude
  if (!listed) return jsonResponse({ error: "not a repo the Fleet panel lists" }, 403);
  const out = await openClaude(dir);
  record("ui.claude", dir, out);
  return jsonResponse({ dir, ...out }, out.exit === 0 ? 200 : 502, noStore);
}
// ── /data: a page per source and table; the register is read on every request, so an edit shows on reload ──
function dataResponse(port: number, crumbs: DataView["crumbs"], body: DataView["body"], status: number, head: boolean): Response {
  const nonce = randomBytes(16).toString("base64");
  const headers = { ...noStore, "content-type": "text/html; charset=utf-8",
    "content-security-policy": `default-src 'none'; style-src 'nonce-${nonce}'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'` }; // guard:data-csp
  return new Response(head ? null : dataHtml({ host: `127.0.0.1:${String(port)}`, mode: "read-only", crumbs, body }, nonce), { status, headers });
}
async function dataRoute(req: Request, url: URL, port: number): Promise<Response> {
  const head = req.method === "HEAD";
  const parts = url.pathname.replace(/\/$/, "").split("/").slice(2);
  let names: string[];
  try { names = parts.map((x) => decodeURIComponent(x)); } catch { return new Response("bad path\n", { status: 400 }); }
  if (names.length > 2 || names.some((x) => x === "")) return new Response("not found\n", { status: 404 });
  const [id, table] = names;
  const reg = await registry();
  if (id === undefined) return dataResponse(port, crumbsOf(), sourcesView(reg), 200, head);
  const src = reg.sources.find((x) => x.id === id); // guard:data-source
  if (!src) return dataResponse(port, crumbsOf(), { kind: "error", message: `${id} is not a source in ${DATA_FILE}` }, 404, head);
  // a source the register names but that cannot be read answers 422, so a check of the status sees it
  if (table === undefined) { const listing = await tablesOf(src, SHEETS); return dataResponse(port, crumbsOf(id), tablesView(src, listing), "error" in listing ? 422 : 200, head); }
  const paged = await pageOf(src, table, queryOf(url.searchParams), SHEETS);
  return dataResponse(port, crumbsOf(id, table), pagedView(id, table, paged), "missing" in paged ? 404 : "error" in paged ? 422 : 200, head);
}
const isData = (p: string) => p === "/data" || p.startsWith("/data/");

const POSTS: Readonly<Record<string, (req: Request) => Promise<Response>>> = {
  "/refresh": async () => { await refreshAll(); return new Response("{}\n", { headers: { ...noStore, "content-type": "application/json" } }); },
  "/run": runRoute, "/kick": kickRoute, "/claude": claudeRoute,
};
function readRoute(req: Request, url: URL, port: number): Promise<Response> | Response | null {
  if (url.pathname === "/") return page(req, port);
  if (isData(url.pathname)) return dataRoute(req, url, port);
  return url.pathname === "/events" && req.method === "GET" ? events() : null;
}
async function route(req: Request, url: URL, port: number): Promise<Response> {
  const read = req.method === "GET" || req.method === "HEAD" ? readRoute(req, url, port) : null;
  if (read) return read;
  const post = req.method === "POST" && Object.hasOwn(POSTS, url.pathname) ? POSTS[url.pathname] : undefined;
  return post ? post(req) : new Response("not found\n", { status: 404 });
}

let lastActive = Date.now();
const start = Date.now();

let server: ReturnType<typeof Bun.serve>;
try { server = serve(); } catch (e) { console.error(`harbor ui: cannot listen on 127.0.0.1:${String(num("--port", 0))}: ${String(e).slice(0, 120)}`); process.exit(1); }
function serve() { return Bun.serve({
  hostname: "127.0.0.1", // guard:bind
  port: num("--port", 0),
  idleTimeout: 120,
  maxRequestBodySize: 4096,
  development: false, // guard:dev  no error page with source and paths
  error() { return new Response("error\n", { status: 500, headers: { "content-type": "text/plain" } }); }, // guard:error
  async fetch(req) {
    const port = server.port ?? 0;
    const ok = admit(req, port);
    if (ok instanceof Response) return ok;
    if (ok.url.pathname !== "/events") lastActive = Date.now();
    return ok.exchange ? exchangeCode(port) : route(req, ok.url, port);
  },
}); }

const base = `http://127.0.0.1:${String(server.port ?? 0)}/`;
console.log(`harbor ui: ${base}?token=${CODE}`);
console.log(`harbor ui: ${MODE}, 127.0.0.1 only, the link opens once, stops after ${String(Math.round(IDLE_MS / 1000))}s idle; ctrl-c to stop now`);
if (LANDING === "/") void refreshAll(); // warm at boot: the panels run while the browser opens, so the first page finds results
if (process.argv.includes("--open")) {
  const opener = process.platform === "darwin" ? "open" : "xdg-open";
  try { Bun.spawn([opener, `${base}?token=${CODE}`], { stdin: "ignore", stdout: "ignore", stderr: "ignore" }); } catch { console.error(`harbor ui: no ${opener} here; open the URL above`); }
}

const idle = setInterval(() => {
  if (Date.now() - lastActive < IDLE_MS) return; // guard:idle
  clearInterval(idle);
  console.log(`harbor ui: stopped after ${String(Math.round((Date.now() - start) / 1000))}s, idle for ${String(Math.round(IDLE_MS / 1000))}s`);
  void server.stop(true);
  killLive();
  process.exit(0);
}, Math.min(1000, Math.max(100, IDLE_MS / 4)));
for (const sig of ["SIGINT", "SIGTERM", "SIGHUP"] as const) process.on(sig, () => { void server.stop(true); killLive(); process.exit(0); });
