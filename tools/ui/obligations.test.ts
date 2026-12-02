// obligations.test.ts (harbor#737) — obligations.ts: the Obligations tab's decisions, before any HTML. Each case names its mutant in tests/status/console/unit.test.sh.
import { beforeEach, describe, expect, test } from "bun:test";
import { ageText, approvalCommand, beginView, headline, obligationsModel, safeLink, shapeProblem, views } from "./obligations.ts";

const row = (id: string, over: Record<string, unknown> = {}) => ({ id, kind: "pr", subject: id, repo: "r", owner: "o", title: `t ${id}`, link: "", state: "open", age_s: 100, ...over });
const doc = (obligations: unknown[], sources: Record<string, unknown> = { gh: { ok: true } }) => ({ generated_ts: "g", sources, obligations, proposals: [] });
beforeEach(() => { views.base = null; views.baseAt = null; views.last = null; });

describe("safeLink", () => {
  test("an https link comes back re-serialised", () => { expect(safeLink("https://github.com/a/b/pull/1")).toBe("https://github.com/a/b/pull/1"); }); // mutant: link-href
  test("javascript:, http: and a non-string come back empty", () => { // mutant: https-only
    expect([safeLink("javascript:alert(1)"), safeLink("http://x"), safeLink(7)]).toEqual(["", "", ""]);
  });
});

describe("ageText", () => {
  test("seconds, minutes, hours and days at their boundaries", () => { // mutant: age
    expect([ageText(89), ageText(90), ageText(5400), ageText(172800), ageText(-1)]).toEqual(["89s", "1m", "1h", "2d", "age unknown"]);
  });
});

describe("approvalCommand", () => {
  test("an approval of a GitHub PR gets its review and merge commands", () => { // mutant: approve-cmd
    expect(approvalCommand({ kind: "approval", link: "https://github.com/acme/w/pull/12" })).toBe("gh pr review 12 -R acme/w --approve && gh pr merge 12 -R acme/w --merge --auto");
  });
  test("a link with a shell tail, or a row that is not an approval, gets none", () => { // mutant: pr-link
    expect([approvalCommand({ kind: "approval", link: "https://github.com/acme/w/pull/9;id" }), approvalCommand({ kind: "intent", link: "https://github.com/acme/w/pull/9" })]).toEqual(["", ""]);
  });
});

describe("shapeProblem", () => {
  test("each part of the frozen shape that is missing is named", () => { // mutant: shape
    expect([shapeProblem([]), shapeProblem({ sources: {} }), shapeProblem({ obligations: [] }), shapeProblem(doc([]))])
      .toEqual(["output is not a JSON object", "output has no obligations list", "output has no sources map", ""]);
  });
});

describe("headline", () => {
  test("yours counts the operator's intents and approvals only", () => { // mutant: yours
    expect(headline(doc([row("a", { owner: "operator", kind: "intent" }), row("b", { owner: "operator", kind: "pr" }), row("c")]))).toBe("1 yours · 3 listed");
  });
  test("dead sources are never all clear", () => { expect(headline(doc([], { gh: { ok: false } }))).toBe("none listed · 1 source down"); }); // mutant: down
});

describe("the view baseline", () => {
  test("a row not listed at the previous view is new, and only that row", () => { // mutant: new
    beginView(doc([row("a")]), 1);
    beginView(doc([row("a"), row("b")]), 2);
    const flat = obligationsModel(doc([row("a"), row("b")])).views[0]?.groups[0]?.rows ?? [];
    expect(flat.map((r) => [r.subject, r.isNew])).toEqual([["b", true], ["a", false]]);
  });
  test("an answer that is not the frozen shape leaves the baseline alone", () => { // mutant: baseline
    beginView(doc([row("a")]), 1);
    beginView({ nope: true }, 2);
    expect(views.last?.at).toBe(1);
  });
});

describe("obligationsModel", () => {
  test("a grouping puts the group holding something overdue first", () => { // mutant: group-order
    const m = obligationsModel(doc([row("a", { repo: "quiet", age_s: 9000 }), row("b", { repo: "loud", state: "overdue" })]));
    expect(m.views.find((v) => v.id === "repo")?.groups.map((g) => g.key)).toEqual(["loud", "quiet"]);
  });
  test("closed rows are folded out of the open list, and an unknown state is only counted", () => { // mutant: other
    const m = obligationsModel(doc([row("a"), row("b", { state: "closed" }), row("c", { state: "weird" })]));
    expect([m.liveTotal, m.closedTotal, m.other]).toEqual([1, 1, 1]);
  });
  test("a long field is clipped, and says so", () => { // mutant: clip
    const m = obligationsModel(doc([row("a", { title: "x".repeat(500) })]));
    expect(m.views[0]?.groups[0]?.rows[0]?.title).toBe("x".repeat(200) + "…");
  });
  test("sources that did not answer are listed first", () => { // mutant: src-order
    const m = obligationsModel(doc([], { a: { ok: true }, b: { ok: false, reason: "down" } }));
    expect(m.sources.map((s) => [s.name, s.ok, s.reason])).toEqual([["b", false, "down"], ["a", true, "no reason given"]]);
  });
});
