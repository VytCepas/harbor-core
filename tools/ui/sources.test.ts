// sources.test.ts (harbor#737) — sources.ts: the allowlist, the action inputs and the one runner. Each case names its mutant in tests/status/console/unit.test.sh.
import { describe, expect, test } from "bun:test";
import { tmpdir } from "node:os";
import { claudeDir, displayCmd, fleetCli, fleetCliDefault, JOB_LABEL, kickable, makePanels, runPanel, type Panel } from "./sources.ts";

// The commands are inline (/bin/sh -c), so the tests write no file: lint.typescript-tool-shape bans writes in tools/.
const DIR = tmpdir();
const shPanel = (body: string, over: Partial<Panel> = {}): Panel => ({ id: "t", title: "T", tab: "state", argv: ["/bin/sh", "-c", body], okExits: [0, 1], timeoutMs: 5000, view: { kind: "text" }, ...over });

describe("JOB_LABEL", () => {
  test("com.<system>.<part>… passes", () => { expect(["com.harbor.a", "com.harbor.alpha-check.x"].map((l) => JOB_LABEL.test(l))).toEqual([true, true]); }); // mutant: label-com
  test("a missing part, an empty part, a capital, a shell tail or a dash in the system fails", () => { // mutant: label-parts
    expect(["com.harbor", "com.harbor..x", "com.Harbor.x", "com.harbor.a; true", "com.har-bor.x", "org.harbor.x"].map((l) => JOB_LABEL.test(l))).toEqual([false, false, false, false, false, false]);
  });
});

describe("what a row may act on", () => {
  test("Run now only for an installed, loaded job that is not always on", () => { // mutant: kickable
    const r = { label: "com.harbor.a", installed: true, loaded: true, schedule: "daily" };
    expect([kickable(r), kickable({ ...r, loaded: false }), kickable({ ...r, schedule: "always on" })]).toEqual(["com.harbor.a", undefined, undefined]);
  });
  test("Open Claude only in an absolute path of plain characters", () => { // mutant: claude-dir
    expect([claudeDir({ descriptor: { path: "/a/b" } }), claudeDir({ descriptor: { path: "/a/../b" } }), claudeDir({ descriptor: { path: "/a\"b" } })]).toEqual(["/a/b", undefined, undefined]);
  });
});

describe("makePanels", () => {
  test("an action switched off takes its buttons away", () => { // mutant: switch
    const off = makePanels("/r", "/c", "/h", "f", { runNow: false, openClaude: false });
    const views = off.map((p) => p.view).filter((v) => v.kind === "json-table");
    expect(views.some((v) => v.kick !== undefined || v.claude !== undefined)).toBe(false);
    const on = makePanels("/r", "/c", "/h", "f");
    expect(on.map((p) => p.view).some((v) => v.kind === "json-table" && v.kick !== undefined)).toBe(true);
  });
  test("a command is shown with the checkout and home shortened", () => { // mutant: display
    const p = makePanels("/r", "/c", "/h", "f").find((x) => x.id === "checks");
    expect(p && displayCmd(p, "/r", "/c")).toBe("tail -n 40 ~/cache/checks.log");
  });
});

describe("the panel table", () => {
  const T = makePanels("/r", "/c", "/home", "f");
  const byId = (id: string) => { const p = T.find((x) => x.id === id); if (!p) throw new Error(id); return p; };
  const cells = (id: string, row: Record<string, unknown>) => { const v = byId(id).view; return v.kind === "json-table" ? v.columns.map((c) => c.get(row)) : []; };
  const head = (id: string, text: string, json?: unknown) => byId(id).headline?.({ text, json });
  test("each table panel reads its row's fields, and a missing one says unknown", () => { // mutant: columns
    expect(cells("monitors", { verdict: "red", id: "c1", origin: "core", schedule: "daily", age_h: 0.5, subjects: 3 })).toEqual(["red", "c1", "core", "daily", "<1h ago", "3"]);
    expect(cells("monitors", { age_h: 50 })).toEqual(["unknown", "unknown", "unknown", "unknown", "2d ago", ""]);
    expect(cells("jobs", { label: "com.harbor.a", schedule: "daily", installed: true, loaded: false, runs: 2, last_exit: 0 })).toEqual(["com.harbor.a", "daily", "installed, not loaded", "2", "0"]);
    expect(cells("jobs", { installed: true })).toEqual(["unknown", "unknown", "installed, launchctl did not answer", "", ""]);
    expect(cells("fleet", { descriptor: { name: "p" }, status: { branch: "main", dirty: true, ahead: 1, behind: 0, last_commit: "c" } })).toEqual(["p", "main", "dirty", "1/0", "c"]);
    expect(cells("fleet", {})).toEqual(["unknown", "unknown", "unknown", "unknown", "unknown"]);
    expect(cells("sessions", { name: "s", status: "idle", kind: "k", tree: "/home/x", branch: "b" })).toEqual(["s", "idle", "k", "~/x", "b"]);
    expect(cells("prs", { number: 5, title: "t", headRefName: "b", isDraft: true, updatedAt: "u" })).toEqual(["5", "t", "b", "draft", "u"]);
    expect(cells("due", { id: "fleet-watch", due: "overdue 3d", last: "ok 5d ago", command: "harbor run fleet-watch" })).toEqual(["fleet-watch", "overdue 3d", "ok 5d ago", "harbor run fleet-watch"]);
    expect(cells("due", {})).toEqual(["unknown", "unknown", "unknown", "unknown"]);
    expect(cells("tasks", { slug: "s", done: 2, total: 5, title: "T", path: "p" })).toEqual(["s", "2/5", "T", "p"]);
    expect(cells("tasks", { state: "malformed", problem: "no checklist" })[1]).toBe("malformed: no checklist");
  });
  test("each panel's headline reads its own output", () => { // mutant: headlines
    expect(head("monitors", "", [{ verdict: "red" }, { verdict: "green" }, { verdict: "red" }])).toBe("2 red · 1 green");
    expect(head("monitors", "", [])).toBe("none");
    expect(head("jobs", "", [{ loaded: true }, { loaded: false }])).toBe("1 of 2 loaded");
    expect([head("fleet", "", [{}]), head("sessions", "", [{}, {}]), head("prs", "", []), head("prs", "", {})]).toEqual(["1 repos", "2 live", "0 open", undefined]);
    expect([head("due", "", []), head("due", "", [{}, {}]), head("due", "", {})]).toEqual(["none due", "2 due", undefined]);
    expect(head("due", "", [{ state: "registry-unreadable" }, { state: "suggest" }])).toBe("registry unreadable");
    expect(byId("due").okExits).toEqual([0, 3]); // exit 3 is the unreadable registry, which the panel shows as a row and never as unavailable
    expect([head("due", "", [{ state: "suggest" }]), head("due", "", [{}, { state: "suggest" }])]).toEqual(["none due · suggestion", "1 due · suggestion"]);
    expect(head("tasks", "", [{ state: "malformed" }, {}])).toBe("1 malformed · 1 active");
    expect(head("floor", "x\nfloor-verify: 2 ok, 1 failed, 0 warnings")).toBe("1 failed · 2 ok");
    expect([head("context", "3 ok, 0 failed, 2 warnings"), head("context", "3 ok, 0 failed, 0 warnings"), head("context", "no summary")]).toEqual(["3 ok · 2 warn", "3 ok", undefined]);
    expect([head("findings", "open: 4"), head("checks", "[check:a.b] 2026-01-01T00:00:00Z red more"), head("guards", "  3 x foo"), head("memory", "[check:memory.route] 2 blind")])
      .toEqual(["4 open", "red · a.b", "1 repeat shapes", "2 blind"]);
    expect([head("backlog", "  #12 x"), head("worktrees", "SKIP a\nPRUNE b"), head("register", "| `a` |\n| `b` |")]).toEqual(["1 flagged", "2 worktrees", "2 checks"]);
  });
  test("with no roots.tsv row the fleet CLI is the shipped name", () => { // mutant: fleet-default
    expect(fleetCli("/nonexistent")).toBe(fleetCliDefault);
  });
});

describe("runPanel", () => {
  test("an answer exit is ok or problem, with its text", async () => { // mutant: problem
    const r = await runPanel(shPanel("echo hi; exit 1"), DIR);
    expect([r.status, r.exit, r.text]).toEqual(["problem", 1, "hi\n"]);
  });
  test("any other exit is unavailable, with its first line", async () => { // mutant: okexits
    const r = await runPanel(shPanel("echo boom >&2; exit 2"), DIR);
    expect([r.status, r.reason]).toEqual(["unavailable", "exit 2: boom"]);
  });
  test("a missing script is unavailable before anything starts", async () => { // mutant: missing
    expect((await runPanel({ ...shPanel(""), argv: ["sh", "/nonexistent/harbor-ui-gone.sh"] }, DIR)).reason).toContain("is not on this box");
  });
  test("a command past its timeout is unavailable", async () => { // mutant: timeout
    const r = await runPanel(shPanel("sleep 5", { timeoutMs: 200 }), DIR);
    expect(r.reason).toBe("timed out after 0s");
  });
  test("a table that did not print JSON is unavailable, never an empty table", async () => { // mutant: notjson
    const r = await runPanel(shPanel("echo nope", { view: { kind: "json-table", rows: () => [], columns: [] } }), DIR);
    expect(r.reason).toBe("output is not JSON");
  });
  test("the Obligations tab refuses JSON that is not its frozen shape", async () => { // mutant: ob-shape
    const r = await runPanel(shPanel("echo '{\"obligations\":[]}'", { view: { kind: "obligations" } }), DIR);
    expect(r.reason).toBe("output has no sources map");
  });
  test("stdout and stderr are one text, and silence is unavailable", async () => { // mutant: joined
    const both = await runPanel(shPanel("printf a; echo b >&2"), DIR);
    const none = await runPanel(shPanel("true"), DIR);
    expect([both.text, none.reason]).toEqual(["a\nb\n", "the command printed nothing"]);
  });
});
