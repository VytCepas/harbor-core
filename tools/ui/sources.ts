// The console's allowlist (harbor#738): every command `harbor ui` may run, in ONE table, each an argument array.
// A request names a panel id and nothing else; no command text, path or argument ever comes from the wire.
// Adding a panel (the Obligations tab, harbor#1053) is one entry here and nothing else.
import { at, cell, num, rowsOf, str, type Obj } from "./json.ts";
import { headline as obligationsHeadline, shapeProblem as obligationsShape, OB_MAX_BYTES } from "./obligations.ts";

/** One column of a table panel: its header and how a row's cell text is read. */
export interface Column { readonly label: string; readonly get: (row: Obj) => string }
/** How a panel's output is shown. */
export type View =
  | { readonly kind: "text"; readonly quiet?: RegExp }                          // quiet: lines that are healthy, folded away
  | { readonly kind: "json-table"; readonly rows: (json: unknown) => Obj[]; readonly columns: readonly Column[];
      readonly kick?: (row: Obj) => string | undefined;   // kick: the job label a row may start
      readonly claude?: (row: Obj) => string | undefined } // claude: the repo directory a row may open Claude in (harbor#740)
  | { readonly kind: "pipe-table"; readonly columns: readonly { readonly label: string; readonly col: number }[] }
  | { readonly kind: "obligations" };                                    // harbor#1053: obligations.ts renders it; its JSON shape is checked on arrival
/** One panel: the command it runs, the tab it sits on, and how its output is read. */
export interface Panel {
  readonly id: string;
  readonly title: string;
  readonly tab: string;
  readonly argv: readonly string[];
  readonly okExits: readonly number[];   // exits that are an answer; any other exit is "unavailable"
  readonly timeoutMs: number;
  readonly view: View;
  readonly note?: string;
  readonly headline?: (r: Parsed) => string | undefined;
}
/** A panel's output as its headline reads it. */
export interface Parsed { readonly text: string; readonly json?: unknown }
/** The last run of a panel's command. */
export interface Result {
  readonly status: "ok" | "problem" | "unavailable";
  readonly reason: string;
  readonly exit: number | null;
  readonly text: string;
  readonly json?: unknown;
  readonly ranAt: number;
  readonly ms: number;
}
// Monitoring first: what is watched and what it last said is the console's main question (operator, 2026-11-22).
export const TABS = [{ id: "monitoring", title: "Monitoring" }, { id: "schedules", title: "Schedules" }, { id: "state", title: "State" },
  { id: "work", title: "Work" }, { id: "obligations", title: "Obligations" }] as const;

const MAX_BYTES = 256 * 1024;
const lines = (t: string) => t.split("\n");
const lastMatch = (t: string, re: RegExp) => lines(t).reverse().map((l) => re.exec(l)).find((m) => m !== null) ?? null;
const countOf = (t: string, re: RegExp) => lines(t).filter((l) => re.test(l)).length;
const SUMMARY = /(\d+) ok, (\d+) failed, (\d+) warnings\s*$/;
const logSummary = (r: Parsed) => {
  const m = lastMatch(r.text, SUMMARY);
  if (!m) return undefined;
  const [, ok = "0", failed = "0", warn = "0"] = m;
  return +failed > 0 ? `${failed} failed · ${ok} ok` : +warn > 0 ? `${ok} ok · ${warn} warn` : `${ok} ok`; // short: a tile is one line
};
const dash = (v: unknown) => (v === undefined || v === null || v === "" ? "unknown" : cell(v));
const ago = (h: unknown) => (typeof h !== "number" ? "—" : h < 1 ? "<1h ago" : h < 48 ? `${String(h)}h ago` : `${String(Math.floor(h / 24))}d ago`);
const tally = (j: unknown, key: string, order: readonly string[]) => {
  if (!Array.isArray(j)) return undefined;
  const rows = rowsOf(j);
  const n = (v: string) => rows.filter((r) => at(r, key) === v).length;
  return order.filter((v) => n(v) > 0).map((v) => `${String(n(v))} ${v}`).join(" · ") || "none";
};
const count = (j: unknown, unit: string) => (Array.isArray(j) ? `${String(j.length)} ${unit}` : undefined);
const aheadBehind = (v: unknown) => (v === undefined || v === null ? "?" : cell(v));
const legacy = (v: unknown) => (v === undefined ? "undefined" : v === null ? "null" : cell(v)); // a plan missing a count says "undefined", as before; a non-scalar count prints empty

// The fleet CLI's name is a roots.tsv row (HARBOR_SCOPE_FLEET_CONTROLLER_BIN), the same one every bin/ script reads, so a rename of fleet's console script is one row
// there and not a second edit here. Read once, when the table is built; a row that does not resolve to a plain command name falls back to the shipped name.
/** The fleet CLI's shipped name, used when roots.tsv does not name one. */
export const fleetCliDefault = "projects-orchestrator";
/** The fleet CLI's command name, from roots.tsv's HARBOR_SCOPE_FLEET_CONTROLLER_BIN, or the shipped name. */
export function fleetCli(root: string): string {
  try {
    const r = Bun.spawnSync(["sh", `${root}/bin/scope-roots.sh`, "--get", "HARBOR_SCOPE_FLEET_CONTROLLER_BIN"], { cwd: root, stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout: 10_000 });
    const name = new TextDecoder().decode(r.stdout).trim().split("/").pop() ?? "";
    return r.exitCode === 0 && /^[A-Za-z0-9][A-Za-z0-9._-]*$/.test(name) ? name : fleetCliDefault;
  } catch {
    return fleetCliDefault;
  }
}

// Each action the page can take has an off switch (contracts/env.tsv): off, its buttons are not drawn and server.ts refuses it.
/** Which of the page's two actions are on. */
export interface Actions { readonly runNow: boolean; readonly openClaude: boolean }
/** Both actions on: the default when no switch says otherwise. */
export const ALL_ACTIONS: Actions = Object.freeze({ runNow: true, openClaude: true });
/** The allowlist: every panel the console shows, each with the one command it may run. */
export function makePanels(root: string, cfg: string, home: string, fleet: string = fleetCli(root), actions: Actions = ALL_ACTIONS): readonly Panel[] {
  const sh = (script: string, ...args: string[]) => ["sh", `${root}/bin/${script}`, ...args];
  const short = (p: unknown) => (typeof p === "string" && p.startsWith(home) ? "~" + p.slice(home.length) : p);
  return Object.freeze([
    { id: "due", title: "Due manual jobs", tab: "monitoring", argv: sh("status-due.sh", "--json"), okExits: [0, 3], timeoutMs: 10_000, // exit 3: the registry is unreadable, and a row says so
      note: "manual jobs that are due, most overdue first, then the runners suggestion; copy the command into a terminal (the console starts nothing here, and has no button for it)",
      view: { kind: "json-table", rows: rowsOf, columns: [
        { label: "job", get: (r) => dash(r["id"]) }, { label: "due", get: (r) => dash(r["due"]) },
        { label: "last", get: (r) => dash(r["last"]) }, { label: "command", get: (r) => dash(r["command"]) }] },
      headline: (r) => { // a `suggest` row is the runners suggestion, not a job: counted apart
        if (!Array.isArray(r.json)) return undefined;
        if (rowsOf(r.json).some((x) => x["state"] === "registry-unreadable")) return "registry unreadable";
        const sug = rowsOf(r.json).filter((x) => x["state"] === "suggest").length, jobs = r.json.length - sug;
        return (jobs === 0 ? "none due" : `${String(jobs)} due`) + (sug > 0 ? " · suggestion" : "");
      } },
    { id: "monitors", title: "Checks", tab: "monitoring", argv: sh("status-monitors.sh", "checks", "--json"), okExits: [0, 1], timeoutMs: 60_000,
      note: "every check in the composed register, worst first; a result is the check's own receipt, and \"no receipt\" means it runs at commit or in CI, not that it never ran",
      view: { kind: "json-table", rows: rowsOf, columns: [
        { label: "result", get: (r) => dash(r["verdict"]) }, { label: "check", get: (r) => dash(r["id"]) }, { label: "from", get: (r) => dash(r["origin"]) },
        { label: "schedule", get: (r) => dash(r["schedule"]) }, { label: "last run", get: (r) => ago(r["age_h"]) },
        { label: "subjects", get: (r) => cell(num(r, "subjects")) }] },
      headline: (r) => tally(r.json, "verdict", ["red", "unreadable", "stood-down", "stale", "green", "no receipt"]) },
    { id: "jobs", title: "Scheduled jobs", tab: "schedules", argv: sh("status-monitors.sh", "jobs", "--json"), okExits: [0, 1], timeoutMs: 60_000,
      note: `every launchd job: the templates harbor, the private layer and each governed repo keep, and what is installed in ~/Library/LaunchAgents${actions.runNow ? "; Run now starts a loaded one once" : ""}`,
      view: { kind: "json-table", rows: rowsOf, columns: [
        { label: "job", get: (r) => dash(r["label"]) }, { label: "schedule", get: (r) => dash(r["schedule"]) },
        { label: "state", get: (r) => (!r["installed"] ? "not installed" : r["loaded"] === true ? "loaded" : r["loaded"] === false ? "installed, not loaded" : "installed, launchctl did not answer") },
        { label: "runs", get: (r) => cell(r["runs"]) }, { label: "last exit", get: (r) => cell(r["last_exit"]) }],
      ...(actions.runNow ? { kick: kickable } : {}) },
      headline: (r) => (Array.isArray(r.json) ? `${String(rowsOf(r.json).filter((x) => Boolean(x["loaded"])).length)} of ${String(r.json.length)} loaded` : undefined) },
    { id: "floor", title: "Floor", tab: "state", argv: sh("admission-verify.sh", "--live"), okExits: [0, 1], timeoutMs: 120_000,
      view: { kind: "text", quiet: /^\s*ok:/ }, headline: logSummary },
    { id: "findings", title: "Findings", tab: "state", argv: sh("lint-findings.sh", "report"), okExits: [0, 1], timeoutMs: 60_000,
      note: "the findings store (harbor#590); no accept button until #741",
      view: { kind: "text" }, headline: (r) => { const m = lastMatch(r.text, /open: (\d+)/); return m ? `${m[1] ?? ""} open` : undefined; } },
    { id: "register", title: "Check register", tab: "state", argv: ["grep", "-E", "^\\| `", `${root}/docs/reference/checks.md`], okExits: [0], timeoutMs: 10_000,
      view: { kind: "pipe-table", columns: [{ label: "id", col: 0 }, { label: "schedule", col: 2 }, { label: "notifies", col: 3 }] },
      headline: (r) => `${String(countOf(r.text, /^\| `/))} checks` },
    { id: "checks", title: "Check alerts", tab: "state", argv: ["tail", "-n", "40", `${cfg}/cache/checks.log`], okExits: [0], timeoutMs: 10_000,
      note: "the last 40 lines of checks.log: the delta, never a census",
      view: { kind: "text" }, headline: (r) => { const m = lastMatch(r.text, /\[check:([^\]]+)\] \S+ (\S+)/); return m ? `${m[2] ?? ""} · ${m[1] ?? ""}` : undefined; } }, // the line is `[check:<id>] <time> <verdict> …`: verdict first, a tile cuts the end
    { id: "guards", title: "Guard blocks", tab: "state", argv: sh("admission-observe-report.sh", "--fp"), okExits: [0], timeoutMs: 120_000,
      note: "false-positive candidates; the floor's own probe traffic is dropped first (harbor#560), so a self-test is never ranked",
      view: { kind: "text" }, headline: (r) => { const n = countOf(r.text, /^\s+\d+ x /); return n > 0 ? `${String(n)} repeat shapes` : undefined; } },
    { id: "context", title: "Context", tab: "state", argv: sh("context-budget.sh", "--check"), okExits: [0, 1], timeoutMs: 60_000,
      view: { kind: "text" }, headline: logSummary },
    { id: "memory", title: "Memory", tab: "state", argv: sh("memory-route.sh", "--live"), okExits: [0, 1], timeoutMs: 60_000,
      view: { kind: "text", quiet: /^\s+ok\s/ },
      headline: (r) => lastMatch(r.text, /^\[check:memory\.route\] (.*)$/)?.[1] },
    { id: "backlog", title: "Backlog", tab: "state", argv: sh("standard-issue-label.sh", "--audit"), okExits: [0, 1], timeoutMs: 90_000,
      note: "open issues missing an axis, and themes whose members cite no sibling",
      view: { kind: "text" }, headline: (r) => { const n = countOf(r.text, /^\s+#\d+/); return n > 0 ? `${String(n)} flagged` : undefined; } },
    { id: "fleet", title: "Fleet", tab: "work", argv: [fleet, "snapshot", "--json"], okExits: [0], timeoutMs: 90_000,
      view: { kind: "json-table", rows: rowsOf, columns: [
        { label: "project", get: (r) => dash(at(r, "descriptor", "name")) },
        { label: "branch", get: (r) => dash(at(r, "status", "branch")) },
        { label: "tree", get: (r) => { const d = at(r, "status", "dirty"); return d === undefined ? "unknown" : d ? "dirty" : "clean"; } },
        { label: "ahead/behind", get: (r) => (r["status"] ? `${aheadBehind(at(r, "status", "ahead"))}/${aheadBehind(at(r, "status", "behind"))}` : "unknown") },
        { label: "last commit", get: (r) => dash(at(r, "status", "last_commit")) }], ...(actions.openClaude ? { claude: claudeDir } : {}) },
      headline: (r) => count(r.json, "repos") },
    { id: "sessions", title: "Sessions", tab: "work", argv: sh("context-peers.sh", "--json"), okExits: [0], timeoutMs: 30_000,
      view: { kind: "json-table", rows: rowsOf, columns: [
        { label: "name", get: (r) => dash(r["name"]) }, { label: "status", get: (r) => dash(r["status"]) },
        { label: "kind", get: (r) => dash(r["kind"]) }, { label: "tree", get: (r) => dash(short(r["tree"])) },
        { label: "branch", get: (r) => dash(r["branch"]) }] },
      headline: (r) => count(r.json, "live") },
    { id: "worktrees", title: "Worktrees", tab: "work", // --quick: the full merge test is ~12 s a worktree on a busy box and 70 worktrees outlast any timeout
      argv: sh("worktree.sh", "list", "--quick"), okExits: [0], timeoutMs: 60_000,
      view: { kind: "text" }, headline: (r) => { const n = countOf(r.text, /^(SKIP|COLLECT|PRUNE)\s/); return n > 0 ? `${String(n)} worktrees` : undefined; } },
    { id: "prs", title: "Pull requests", tab: "work", argv: ["gh", "pr", "list", "--json", "number,title,headRefName,isDraft,updatedAt", "--limit", "40"],
      okExits: [0], timeoutMs: 30_000,
      view: { kind: "json-table", rows: rowsOf, columns: [
        { label: "#", get: (r) => dash(r["number"]) }, { label: "title", get: (r) => dash(r["title"]) },
        { label: "branch", get: (r) => dash(r["headRefName"]) }, { label: "draft", get: (r) => (r["isDraft"] ? "draft" : "") },
        { label: "updated", get: (r) => dash(r["updatedAt"]) }] },
      headline: (r) => count(r.json, "open") },
    { id: "tasks", title: "Task plans", tab: "work", argv: sh("status-tasks.sh", "list", "--json"), okExits: [0, 1], timeoutMs: 30_000, // exit 1: a plan is malformed, and the table says which
      note: "where each deep task stands (harbor#1648): the active PLAN.md checklists under ~/Deliverables, newest first",
      view: { kind: "json-table", rows: rowsOf, columns: [
        { label: "task", get: (r) => dash(r["slug"]) }, { label: "progress", get: (r) => (r["state"] === "malformed" ? `malformed: ${dash(r["problem"])}` : `${legacy(r["done"])}/${legacy(r["total"])}`) },
        { label: "title", get: (r) => dash(r["title"]) }, { label: "plan", get: (r) => dash(r["path"]) }] },
      headline: (r) => { if (!Array.isArray(r.json)) return undefined; const bad = rowsOf(r.json).filter((p) => p["state"] === "malformed").length;
        return bad > 0 ? `${String(bad)} malformed · ${String(r.json.length - bad)} active` : `${String(r.json.length)} active`; } },
    { id: "obligations", title: "Obligations", tab: "obligations", argv: sh("status-obligations.sh", "show", "--json"), okExits: [0], timeoutMs: 30_000,
      note: "what is unfinished on the box (harbor#1050): new since the last view, then overdue, then oldest",
      view: { kind: "obligations" }, headline: (r) => obligationsHeadline(r.json) },
  ] satisfies Panel[]);
}

const firstLine = (s: string) => (s.split("\n").map((l) => l.trim()).find(Boolean) ?? "").slice(0, 160);
const unavailable = (reason: string, t0: number, exit: number | null = null, text = ""): Result =>
  ({ status: "unavailable", reason, exit, text, ranAt: t0, ms: Date.now() - t0 });

// Process groups of sources still running: stopping the server must reach them, or a ctrl-c or the idle stop orphans them (detached = own group).
const live = new Set<number>();
/** Kill every source still running, with all it forked: the server's stop must not orphan them. */
export function killLive() { for (const g of live) { try { process.kill(-g, "SIGKILL"); } catch { /* already gone */ } } live.clear(); } // guard:shutdown

// The ONE place a process is started. It takes a Panel from the table, never an argv from anywhere else.
interface Ran { readonly out: string; readonly err: string; readonly code: number }
async function collect(p: Panel, root: string, limit: number, t0: number): Promise<Ran | Result> {
  let proc;
  try {
    proc = Bun.spawn([...p.argv], { cwd: root, stdin: "ignore", stdout: "pipe", stderr: "pipe", detached: true, env: { ...process.env, NO_COLOR: "1" } }); // own process group, so a timeout reaches the grandchildren
  } catch {
    return unavailable(`${p.argv[0] ?? "the command"} is not installed on this box`, t0);
  }
  const pid = proc.pid;
  live.add(pid);
  void proc.exited.finally(() => { live.delete(pid); });
  let timer: ReturnType<typeof setTimeout> | undefined;
  const deadline = new Promise<"timeout">((r) => { timer = setTimeout(() => { r("timeout"); }, limit); });
  const done = Promise.all([new Response(proc.stdout).text(), new Response(proc.stderr).text(), proc.exited]);
  const first = await Promise.race([done, deadline]); // guard:deadline
  clearTimeout(timer);
  if (first === "timeout") {
    try { process.kill(-proc.pid, "SIGKILL"); } catch { proc.kill(); } // guard:groupkill
    done.catch(() => undefined);
    return unavailable(`timed out after ${String(Math.round(limit / 1000))}s`, t0);
  }
  const [out, err, code] = first;
  return { out, err, code };
}
// stdout then stderr, as one text: log-lib tools write to either stream; cut at MAX_BYTES and saying so
function joined(out: string, err: string): string {
  const both = err.trim() ? out + (out && !out.endsWith("\n") ? "\n" : "") + err : out;
  return both.length > MAX_BYTES ? both.slice(0, MAX_BYTES) + "\n[output cut]" : both;
}
// A table or the Obligations tab reads its stdout as JSON; a wrong shape is unavailable, never an empty list.
function parsed(p: Panel, out: string, t0: number, code: number): { readonly json: unknown } | Result {
  if (p.view.kind !== "json-table" && p.view.kind !== "obligations") return { json: undefined };
  if (p.view.kind === "obligations" && Buffer.byteLength(out) > OB_MAX_BYTES) return unavailable(`output is larger than ${String(OB_MAX_BYTES / 1048576)} MB`, t0, code); // before JSON.parse: one hostile row must not become a page
  let json: unknown;
  try { json = JSON.parse(out) as unknown; } catch { return unavailable("output is not JSON", t0, code); }
  if (p.view.kind === "obligations") { const bad = obligationsShape(json); if (bad) return unavailable(bad, t0, code); } // not the frozen shape: unavailable, never an empty list
  return { json };
}
function interpret(p: Panel, ran: Ran, t0: number): Result {
  const { out, err, code } = ran;
  if (!p.okExits.includes(code)) return unavailable(`exit ${String(code)}: ${firstLine(err) || firstLine(out) || "no output"}`, t0, code); // guard:exit
  const text = joined(out, err);
  const j = parsed(p, out, t0, code);
  if ("status" in j) return j;
  if (!text.trim()) return unavailable("the command printed nothing", t0, code);
  return { status: code === 0 ? "ok" : "problem", reason: "", exit: code, text, json: j.json, ranAt: t0, ms: Date.now() - t0 };
}
/** Run one panel's command from the table, capped at its timeout (or capMs, if lower), and read what it printed. */
export async function runPanel(p: Panel, root: string, capMs = Infinity): Promise<Result> {
  const t0 = Date.now();
  const script = p.argv[0] === "sh" ? p.argv[1] : undefined;
  if (script !== undefined && !(await Bun.file(script).exists())) return unavailable(`${script.startsWith(root + "/") ? script.slice(root.length + 1) : script} is not on this box`, t0);
  const ran = await collect(p, root, Math.min(p.timeoutMs, capMs), t0);
  return "status" in ran ? ran : interpret(p, ran, t0);
}

// Run now (harbor#738): a loaded, installed launchd job of the Schedules tab, started once by label. Never one that is always on
// (a KeepAlive job is already running), never a label whose shape is not com.<system>.<…>. The label is the only input, and it must
// be a row of the jobs panel's LAST result: the server checks that (guard:kick), this only says which rows offer the button.
/** A launchd job label of the shape com.<system>.<part>[.<part>…]: the system lower-case alphanumeric, each part also allowing `-`. */
export const JOB_LABEL = {
  test(label: string): boolean {
    const [com, system, ...parts] = label.split(".");
    return com === "com" && system !== undefined && /^[a-z0-9]+$/.test(system) && parts.length > 0 && parts.every((x) => /^[a-z0-9-]+$/.test(x));
  },
} as const;
/** The label a Schedules row may start with Run now: an installed, loaded job that is not always on, of the job-label shape. */
export function kickable(r: Obj): string | undefined {
  const label = str(r, "label");
  return r["installed"] === true && r["loaded"] === true && r["schedule"] !== "always on" && label !== undefined && JOB_LABEL.test(label) ? label : undefined;
}
// The other place a process is started: `launchctl kickstart gui/<uid>/<label>`, an argument array, no -k (a running job is left alone).
/** What an action's process said: its exit (null when it never ran) and the first line of its stderr when that was not 0. */
export interface ActionResult { readonly exit: number | null; readonly reason: string }
/** Run now: `launchctl kickstart gui/<uid>/<label>` for one job label, re-checked here (guard:label). */
export async function kickJob(label: string): Promise<ActionResult> {
  if (!JOB_LABEL.test(label)) return { exit: null, reason: "not a job label" }; // guard:label
  const uid = typeof process.getuid === "function" ? process.getuid() : 0;
  try {
    const proc = Bun.spawn(["launchctl", "kickstart", `gui/${String(uid)}/${label}`], { stdin: "ignore", stdout: "pipe", stderr: "pipe" });
    const [err, code] = await Promise.all([new Response(proc.stderr).text(), proc.exited]);
    return { exit: code, reason: code === 0 ? "" : firstLine(err) || `exit ${String(code)}` };
  } catch {
    return { exit: null, reason: "launchctl is not on this box" };
  }
}

// Open Claude here (harbor#740): a Terminal window running `claude` in a repo the Fleet panel listed. The directory is the
// only input; it must be a row of the fleet panel's LAST result (guard:claude, in server.ts) and an absolute path of plain
// characters, re-checked here (guard:claude-dir). It reaches the shell only through AppleScript's `quoted form of`, as an
// osascript argument, never inside a script string. No prompt is passed: a finding's text would become an instruction.
export const CLAUDE_DIR = /^(?!.*(?:^|\/)\.\.?(?:\/|$))\/[A-Za-z0-9._\/ -]{1,500}$/; // no `.` or `..` segment, the first included
/** The directory a Fleet row may open Claude in: its descriptor path, when it is an absolute path of plain characters. */
export function claudeDir(r: Obj): string | undefined {
  const d = str(r, "descriptor", "path");
  return typeof d === "string" && CLAUDE_DIR.test(d) ? d : undefined;
}
const OPEN_CLAUDE = ["on run argv", "tell application \"Terminal\"", "activate",
  "do script \"cd \" & quoted form of (item 1 of argv) & \" && claude\"", "end tell", "end run"];
/** Open Claude here: a Terminal window running `claude` in one repo directory, re-checked here (guard:claude-dir). */
export async function openClaude(dir: string): Promise<ActionResult> {
  if (!CLAUDE_DIR.test(dir)) return { exit: null, reason: "not a repo directory" }; // guard:claude-dir
  try { // where there is no osascript (Linux) the spawn fails and says so: Terminal is macOS only
    const proc = Bun.spawn(["osascript", ...OPEN_CLAUDE.flatMap((l) => ["-e", l]), dir], { stdin: "ignore", stdout: "ignore", stderr: "pipe" });
    const [err, code] = await Promise.all([new Response(proc.stderr).text(), proc.exited]);
    return { exit: code, reason: code === 0 ? "" : firstLine(err) || `exit ${String(code)}` };
  } catch {
    return { exit: null, reason: "osascript is not on this box" };
  }
}

/** A panel's command as the page shows it: the checkout and home prefixes shortened. */
export const displayCmd = (p: Panel, root: string, home: string): string =>
  p.argv.map((a) => (a.startsWith(root + "/") ? a.slice(root.length + 1) : a.startsWith(home + "/") ? "~" + a.slice(home.length) : a)).join(" ");
