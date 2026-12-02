// render.test.ts (harbor#737) — render.ts and the Svelte components: what reaches the page. Each case names its mutant in tests/status/console/unit.test.sh.
import { describe, expect, test } from "bun:test";
import { headline, pageHtml, panelHtml, panelView, tileHtml, tileView } from "./render.ts";
import { makePanels, type Panel, type Result } from "./sources.ts";

const PANELS = makePanels("/root", "/cfg", "/home", "fleet-cli");
const panel = (id: string): Panel => { const p = PANELS.find((x) => x.id === id); if (!p) throw new Error(id); return p; };
const ok = (text: string, json?: unknown): Result => ({ status: "ok", reason: "", exit: 0, text, ...(json === undefined ? {} : { json }), ranAt: 0, ms: 5 });

describe("the client script", () => {
  test("the page's script parses: one syntax error kills tabs, live updates and tile links", () => { // mutant: jsparse
    const page = pageHtml({ panels: PANELS, states: new Map(), root: "/root", home: "/home", nonce: "n", host: "h", mode: "m" });
    const src = /<script nonce="n">([\s\S]*)<\/script>/.exec(page)?.[1] ?? "";
    expect(src.length > 100 && (() => { try { new Bun.Transpiler({ loader: "js" }).scan(src); return true; } catch { return false; } })()).toBe(true);
  });
});

describe("the tiles", () => {
  test("a tile carries its whole headline as its title, so a cut one can still be read", () => { // mutant: tiletitle
    expect(tileHtml(panel("findings"), { running: false, result: ok("open: 4") })).toContain('title="Findings: 4 open"');
  });
  test("a tile says when it ran, and only an unhealthy one says how it ended", () => { // mutant: tilehint
    const at = new Date(0).toLocaleTimeString("sv-SE", { hour: "2-digit", minute: "2-digit" });
    expect([tileView(panel("findings"), { running: false, result: ok("x") }).ctx, tileView(panel("findings"), { running: false, result: { ...ok("x"), status: "problem", exit: 1 } }).ctx])
      .toEqual([`at ${at}`, `problem · at ${at}`]);
  });
});

describe("escaping", () => {
  test("hostile text in a text panel arrives as text, never as a tag", () => { // mutant: at-html
    const html = panelHtml(panel("findings"), { running: false, result: ok('<script>alert(1)</script> & "q"') }, "/root", "/home");
    expect(html).toContain("&lt;script>alert(1)&lt;/script> &amp; \"q\"");
    expect(html).not.toContain("<script>");
  });
  test("a hostile table cell is text too", () => { // mutant: cell-html
    const html = panelHtml(panel("prs"), { running: false, result: ok("[]", [{ number: 1, title: "<img src=x onerror=alert(1)>" }]) }, "/root", "/home");
    expect(html).not.toContain("<img");
  });
  test("an attribute value cannot break out of its quotes", () => { // mutant: attrunesc
    const ob = { generated_ts: 'x" onmouseover="y', sources: { gh: { ok: true, ts: "t" } }, obligations: [], proposals: [] };
    const html = panelHtml(panel("obligations"), { running: false, result: ok("{}", ob) }, "/root", "/home");
    expect(html).toContain('datetime="x&quot; onmouseover=&quot;y"');
    expect(html).not.toContain('datetime="x" onmouseover="y"');
  });
});

describe("the page", () => {
  const page = pageHtml({ panels: PANELS, states: new Map(), root: "/root", home: "/home", nonce: "N0nce", host: "127.0.0.1:1", mode: "read-only" });
  test("Svelte's hydration markers are dropped: the page never hydrates", () => { // mutant: markers
    expect(page).not.toMatch(/<!--[[\]!\d-]*-->/);
  });
  test("the style and the script carry the nonce", () => { // mutant: nonce
    expect(page).toContain('<style nonce="N0nce">');
    expect(page).toContain('<script nonce="N0nce">');
  });
  test("every panel and every tab is there, the first tab pressed", () => { // mutant: tab-pressed
    for (const p of PANELS) expect(page).toContain(`id="p-${p.id}"`);
    expect(page).toContain('data-tab-btn="monitoring" aria-pressed="true"');
    expect(page).toContain('data-tab-btn="work" aria-pressed="false"');
  });
});

describe("the Obligations body", () => {
  const r = (id: string, over: Record<string, unknown> = {}) => ({ id, kind: "approval", subject: id, repo: "r", owner: "operator", title: `t ${id}`, link: "https://github.com/a/b/pull/3", state: "open", age_s: 100, deadline_ts: "", ...over });
  const ob = { generated_ts: "g", sources: { gh: { ok: true, ts: "t1" }, ev: { ok: false, reason: "down" } }, proposals: [{ title: "p", obligation_id: "o" }],
    obligations: [r("a"), r("b", { owner: "x", state: "overdue" }), r("c", { state: "closed", closed_by: "me", closed_ts: "now" }), r("d", { state: "odd" })] };
  const html = panelHtml(panel("obligations"), { running: false, result: ok("{}", ob) }, "/root", "/home");
  test("a source's time follows its status after one space", () => { // mutant: when-space
    expect(html).toContain('<code>gh</code> ok <span class="muted">t1</span>');
    expect(html).toContain('<code>ev</code> unavailable: down</li>');
  });
  test("Your turn carries the approval's command, the open list its rows, the closed one folded", () => { // mutant: yours-cmd
    expect(html).toContain("<code>gh pr review 3 -R a/b --approve &amp;&amp; gh pr merge 3 -R a/b --merge --auto</code>");
    expect(html).toContain('<span class="badge" data-kind="overdue">overdue</span>');
    expect(html).toContain("<summary>1 closed or abandoned</summary>");
    expect(html).toContain("1 row with a state this tab does not know are not shown.");
  });
  test("a proposal is listed with no control of any kind", () => { // mutant: seam
    expect(html).toContain('<li>p <span class="muted">for o</span></li>');
  });
  test("a grouped view is hidden until chosen", () => { // mutant: hidden
    expect(html).toContain('<div data-view="repo" hidden="">');
    expect(html).toContain('<div data-view="none">');
  });
});

describe("the models", () => {
  test("a panel not yet run says running, and has no body", () => { // mutant: running
    const v = panelView(panel("floor"), { running: true }, "/root", "/home");
    expect([v.status, v.body, v.ran]).toEqual(["running…", null, null]);
  });
  test("an unavailable panel names why, on the panel and on its tile", () => { // mutant: unavailable
    const st = { running: false, result: { status: "unavailable", reason: "gh is not installed", exit: null, text: "", ranAt: 0, ms: 1 } as const };
    expect(panelView(panel("prs"), st, "/root", "/home").status).toBe("unavailable: gh is not installed");
    expect(tileView(panel("prs"), st).ctx).toBe("gh is not installed");
  });
  test("a quiet text panel folds its healthy lines away and keeps the loud ones", () => { // mutant: quiet
    const v = panelView(panel("floor"), { running: false, result: ok("  ok: a\n  FAIL: b\n") }, "/root", "/home");
    expect(v.body?.kind === "text" ? [v.body.lines.map((l) => [l.cls, l.text]), v.body.foldedCount] : null).toEqual([[["bad", "  FAIL: b"]], 1]);
  });
  test("when it ran reads ms, then the exit, each after a separator", () => { // mutant: ran-space
    expect(panelHtml(panel("findings"), { running: false, result: ok("x") }, "/root", "/home")).toContain("</time> · 5 ms · exit 0</span>");
  });
  test("a headline falls back to how the command exited", () => { // mutant: exit-headline
    expect(headline(panel("findings"), { running: false, result: { ...ok("nothing here"), status: "problem", exit: 1 } })).toBe("exit 1");
  });
});
