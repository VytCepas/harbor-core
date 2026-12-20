---
name: doc-atlas
description: "A clickable HTML architecture atlas (pan-and-zoom diagram, a card per component) rendered from archify specs into the deliverable folder. USE WHEN presenting an architecture, a technology stack, a module or connection structure to a person; when an existing atlas needs updating; when somebody asks for a diagram they can click. NOT FOR a status write-up, a what-changed report, findings or test output (terminal, PR body or repo doc), a projection of a TOPOLOGY.md (`topology`), or a page a person studies or learns a topic from (`doc-learning-artifact`)."
argument-hint: [system to draw, or the deliverable folder to update]
owns-content: 'topology-diagram\.sh|archify'
---

# atlas

## Ideal state

**A person opens the file and is looking at the system, not reading about it.**
The drawing fills the stage and can be pushed around and zoomed like any schema
tool. Every box is operable: one click says what that part is, why it is there,
and which files it lives in — in fields, not paragraphs. The reader never scrolls
to learn something; they switch a tab, open a dropdown, or move the canvas.

Testable, in this order:

1. **At rest, the largest thing on screen is the diagram.** If prose occupies the
   first screen, this is a document and it has failed.
2. **Every component answers on click** — what it is, why it exists, where it
   lives — and the panel closes.
3. **Anything the drawing already shows is collapsed**, connections first. The
   panel's open space is for what the picture cannot say.
4. **No page scroll at 1920x1080.** The shell is `100dvh`; the canvas pans, the
   panel scrolls, the page never does.
5. **Every authored string is under its ceiling**, enforced by the build.

## Where the output goes — never a host

**The deliverable folder: the one the task names, else the dated folder of `CLAUDE.md`'s
deliverable rule. Hand over the `file://` link.** The config, the descriptions and the page live in that one
folder, so the deliverable and its source travel together.
`admission-deliverables.sh` enforces it.

**Do not publish it.** Not to an artifact host, not anywhere with a URL. Two
things go wrong and both were paid for: a publish is keyed on the FILE PATH, so
renaming the output silently forks a second copy and leaves a stale page under
the old name; and a hosted page is a copy that drifts the moment the folder is
rebuilt, while a `file://` link always opens what the build just wrote.

## Scan it for vendor ids — and do not trust a clean scan you have not falsified

A deliverable is read by more people than a repo is, so **every file in the
folder gets scanned before the link is handed over — the page and the source and
the data side-car**, not just the page. The side-car is the one that bites:
raw API output carries ids the rendered page never shows. Measured 2026-09-10 —
the HTML was clean and the JSON beside it held a live analytics measurement id,
because the fetch that built it returns the id inside the data-stream object.

**The scan itself is the thing to distrust.** A scanner built on `\b<id>\b` is
blind to the decorated form, and the decorated form is the normal one:

| written | matches | misses |
|---|---|---|
| `\b376556078\b` | a bare id | **`p376556078`** — every analytics deep link |
| `(?<!\d)376556078(?!\d)` | both | a longer number that merely contains it |

`\b` does not fire between a letter and a digit. That page was scanned, reported
**0 leaks**, and was one step from being handed over.

**So the rule is: before the first hand-over of any new deliverable shape, plant
an id and watch the scan go red.** A scan that has never been seen red is not
evidence. This is No.2.10 applied to the one check whose failure is permanent —
you cannot un-send a link.

**Structural ids can stay; credentials cannot.** A property or container id is
usually required for the deep links that make the page useful, and it is already
in the repo. A measurement id, an Ads conversion id or label, a pixel id is
never required for anything a reader does. When you keep one, say in the page
that you kept it and why.

## What this is NOT

**The failure it exists to stop:** an HTML file that says what was done, what
works, what is still open, and what the test suite reported. That is a terminal
message with a stylesheet. Written once, read once, never opened again.

| you have | it goes |
|---|---|
| what changed and whether it works | the terminal, and the PR body |
| findings, gaps, what is still open | a ticket, or a repo doc |
| the evidence behind a decision | the repo, beside the code |
| **what the system IS** | **here** |

## The unification, and what still owns what

Four tools on this box make human-readable output. They are not competitors and
the seams are real; read this before writing a fifth.

| tool | input | output | owner |
|---|---|---|---|
| `topology/bin/topology-diagram.sh` | TOPOLOGY.md Flow table | archify **specs** | `topology` |
| **`atlas/build/build.py`** | **archify specs** | **an interactive atlas** | **here** |
| `topology/bin/report-gen.sh` | TOPOLOGY.md | a tabbed **projection of a map** | `topology` |
| `topology/bin/archify-embed.mjs` | rendered archify pages | an embeddable fragment | `topology` |

**The chain composes:** a map becomes specs becomes an atlas. `topology` owns
mapping and its own projections; this owns turning specs into something a person
clicks.

**`archify-embed.mjs` overlaps `build.py`'s extraction and has a live defect.**
It found the same three facts independently — 2.35% of the page is the drawing,
zero inline colours, archify is dark-first — and scopes tokens to `.af` where
this scopes to `.canvas`. But `extract()` returns each `<svg>` verbatim with **no
ID rewriting**, and its self-test passes a **single** file, so the multi-diagram
collision below cannot be caught by it: any report it builds with more than one
diagram loses its arrowheads. The fix is the same rewrite `build/namespace.py`
does. **Not applied here** — it is a tracked file in a governed tree and the
change belongs on its own branch.

## archify: what is true, measured 2026-09-02

Six things not in its documentation, each of which cost a debugging pass:

1. **The canonical drawing is one `<svg>` inside a ~700 KB viewer document, and it
   carries ZERO hex colours.** Every fill is a class (`c-security`, `t-muted`)
   resolving to a custom property. Lift the `<svg>` plus the rules its classes
   match and both themes come free. 22–26 KB instead of 700.
2. **Inlining more than one archify document collides on IDs.** Four documents put
   four `id="arrowhead"` markers in one page; `url(#arrowhead)` binds to the
   first, which sits in a hidden tab panel, and **a marker inside `display:none`
   paints nothing** — so every diagram after the first silently loses its
   arrowheads. `build/namespace.py` rewrites every `id`, `url(#…)`, `href="#…"`
   and `aria-labelledby` per diagram and asserts no reference dangles.
3. **archify's `:root` is its DARK palette.** The host contract wants light on bare
   `:root`. Invert deliberately, and write all three theme states.
4. **archify names two tokens `--panel` and `--bg`.** On `:root` they repaint the
   host page. Scope them to the canvas; properties inherit.
5. **The SVG already carries the click affordance** — `data-node-id`,
   `data-node-kind`, `data-edge-from/to/label`, plus `role="button"` and
   `tabindex="0"` on every node. Do not build hit targets.
6. **The component schema is `additionalProperties: false` with no description
   field.** `label`, `sublabel`, `tag` are all a component can hold, which is why
   descriptions live outside the spec and why the drift gate has to exist.

Known and not ours: some sequence participants render their brand icon over the
label. Present in archify's own PNG output; do not patch the renderer.

## Previewing

**Serve the wrapped preview, never the bare file.** `python3 -m http.server`
sends no charset, the browser guesses Latin-1, and every `·` becomes `Â·` — a
property of the preview, not the page. `build.py --preview` writes
`preview.html` with the right skeleton around it.

## Finding things, and pointing at them

Thirty components across four tabs is past what anyone scans, so the page carries
three things that only an atlas can:

- **`/` searches every diagram at once**, over label, sublabel, kind, role and tab
  name — so "grant" finds the policy gate without knowing its name.
- **The URL is a location**: `#admission/mcpauth`. It updates as the reader moves
  and restores on load, which is the difference between sending someone *this
  view* and sending them the file plus directions.
- **"Also appears in"** links the same component across diagrams. Matched on
  **label, not id** — ids are per-spec and already differ, while the label is what
  the author asserted is the same thing.

## Running it

```sh
mkdir -p <deliverable folder> && cd $_
cp <specs>/… .            # atlas.config.json + components.json live here
python3 ~/.claude/skills/doc-atlas/build/build.py atlas.config.json --check
# then hand over file://<deliverable folder>/estate.html; `open` is refused inside the sandbox
```

**`--check` builds, serves on an ephemeral port, runs `check.mjs` against a real
Chrome, and tears the server down.** A gate that needs a server, a browser and
node is a gate nobody runs, so the build starts them. It exits non-zero on any
failure, and **127 means the pieces are not on this box — a deferral, not a pass**,
and it says so.

`check.mjs` drives the **real mouse from Node**, never `dispatchEvent` in the
page. That is not a style preference: synthetic `setPointerCapture` throws and is
swallowed, so a dispatched click is never redirected — and the capture bug that
killed all thirty nodes scored **PASS** on a synthetic suite and **0/30** on this
one. A check that aims events at its target cannot discover the target is
unreachable.

`build.py` re-extracts on every run. The drawings are a cache of `just diagrams`
output, and a cache refreshed only when somebody remembers is how a page ends up
showing last week's topology under this week's descriptions — with the drift gate
seeing nothing, because it compares descriptions against the SPEC, not the drawing.

## Output

The `file://` link, and one line per diagram saying how many parts and
connections it carries. Not a description of the page — the person is about to
look at it.


## References

Open one only when the sub-step needs it. Each is one level below this file.

- `references/navigation-graph.md` — wheel/drag/zoom behaviour, the force graph view, 3D, measured traps, what `--check` proves; open when changing or debugging canvas interaction or the graph view.
- `references/size-limits.md` — the three sizing levers and the enforced string ceilings; open when text overflows, a build refuses a length, or the drawing size looks wrong.
- `references/data-layer.md` — which data columns move, the two sharp edges, archify edge-over-edge occlusion; open when wiring `components.json` or the data side-car.
- `references/zones-inside.md` — grouping parts into zones and `inside` views; open when a drawing has 8+ parts or one part needs a deeper drawing.
- `references/exposure-reach-kind.md` — the exposure and reach layers, the third highlight state, `kind` (proposal vs fact), halos; open when the atlas must show who looked, how far something reaches, or proposals.
- `references/findings.md` — the `findings` config, severity/status/basis, `also` for multi-drawing findings, coverage diagnostic; open when the atlas is an audit or carries findings.
- `references/brief.md` — the brief tab and multi-document atlases for several readers; open when prose must live in a tab.
- `references/phone-theme.md` — phone header, pinch-zoom, touch targets, light-by-default theme and side headings; open when checking mobile or theme.
