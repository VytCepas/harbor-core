# Zones and inside views

## Zones: group the parts by who owns or runs them

**A drawing of 8 or more parts gets labelled zones** — archify `boundaries` on an
architecture spec. Undivided, a 21-part data map read as one field; seven zones (the
visit, the client's shop, consent, in the page, the server, the receivers, our warehouse)
made every arrow that crosses a line read as a hand-over, which is the thing the reader is
there to see (operator, 2026-10-19).

```json
"boundaries": [{"kind": "region", "label": "Server: own subdomain", "wraps": ["api", "worker"]},
               {"kind": "security-group", "label": "Trust line: auth", "wraps": ["auth"]}]
```

- **A zone is an owner, a runtime or a trust line**, never a theme. The label names it.
  `security-group` (dashed) is for a trust or consent line, `region` for the rest.
- **One zone per part**, and the members must be contiguous on the grid: a zone is drawn as
  the bounding box of its members, so a foreign part inside that box sits in the wrong zone.
  Place the grid so each zone is a block of cells first, then wrap.
- **A single-part zone is fine** when that part is its own owner or runtime.
- **Look at it.** archify validates the boxes, not whether a label covers an edge label;
  view the screenshot before calling it done.

**The build warns, it does not refuse.** `build.py` prints `zones WARNING` naming every
architecture drawing of 8+ parts with no `boundaries`. A drawing that genuinely has no
ownership lines (a matrix of scenarios, a list of options) sets `"zones_waived": "<why>"`
on its entry in `diagrams`, and the warning names it no more.

## Inside views: one part, drawn deeper

**When one box hides a system of its own, give it an inside view**: a separate diagram that
declares which part it opens. The part's panel then carries **Open the inside view**, the
child's tab sits indented under its parent in the menu, and the child's panel at rest
carries **↑ Inside of <part>** back to it (operator, 2026-10-19).

```json
"diagrams": {
  "map":    {"spec": "map.architecture.json", "parts": "components", "edges": "connections", "tab": "0 · Map"},
  "server": {"spec": "server.architecture.json", "parts": "components", "edges": "connections",
             "tab": "0.1 · Inside the server", "inside": {"diagram": "map", "node": "api"}}
}
```

- **The child declares its parent**, never the other way round, so one key cannot drift
  from a second copy. The build places the child's tab right after its parent's,
  whatever order the config lists them in.
- **The build refuses**: an unknown diagram or part, a diagram inside itself, two inside
  views on one part, and a cycle (`tests/skill/atlas/inside.test.sh`).
- **`--check` walks every pair**: click the part, follow the link down, follow the link
  back, and the panel must name the part again — `inside views open and lead back: N/N`.
- **Draw the inside at the next level of detail, not the same one.** A server's inside view
  shows its intake, triggers and tags; repeating the parent's boxes with new labels is not
  a deeper view.
- **Wide inside views can outgrow archify's checker report.** It died at 64 KB until the
  fix recorded in `vendor/archify/PROVENANCE.md`; a `SyntaxError ... position 6553x` from
  `validate` is that bug, not your spec.


