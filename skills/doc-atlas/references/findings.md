# Findings: config, also, coverage

## Findings: the second subject

**An atlas of a system that is broken has two subjects.** The drawing says what the
system IS; a reader handed one during an audit is asking where it FAILS, and that
answer is a **path** — some nodes and the arrows between them — not a box.

Optional `findings` in the config. Absent, the control is hidden and nothing changes.

```json
"findings": [
  {"id": "F1", "severity": "critical", "label": "The join discards 41-56% of spend",
   "status": "confirmed", "basis": "query", "measured": "2026-09-03",
   "diagram": "join", "nodes": ["arms", "sheet", "allplat"], "edges": ["arms-sheet"],
   "what": "One sentence on the defect. 60 words, hard ceiling.",
   "cost": "EUR 750,664.16", "owner": "adops", "fix": "Move the test into the JOIN",
   "keys": [["joined on", "campaign_name = Names.string_field_0"],
            ["why it deletes", "no match leaves it NULL, and NULL IN (...) is not TRUE"]],
   "tables": [{"title": "What each arm loses", "cols": ["arm", "EUR"],
               "rows": [["LT Google", "189,348.82"],
                        {"cells": ["six arms", "748,570.81"], "mark": "total"}],
               "note": "One line under the table, for what the numbers do not say."}],
   "open": [{"label": "The crosswalk sheet", "href": "https://docs.google.com/spreadsheets/d/*",
             "note": "Column A is the campaign name. The access condition goes here."}]}
]
```

**`status`, `basis` and `measured` are required, and the build refuses a finding
without them.** Severity says how badly it hurts; these say how well it is known, and a
page answering only the first invites the reader to assume the second. Measured on a
client atlas 2026-09-03: five findings the audit marks *"one lane only \u2014 treat as a lead,
not a fact"* rendered identically to the fifteen a critic had re-measured.

| field | values | what it answers |
|---|---|---|
| `status` | `confirmed`, `understated`, `overstated`, `reframed`, `lead` | what the adversarial pass concluded. `lead` renders as an outlined **ONE LANE** badge beside the severity |
| `basis` | `traffic`, `query`, `configuration` | what the claim rests on. This decides ties: in that audit configuration and traffic disagreed four times and traffic won every one |
| `measured` | ISO date | when the evidence was taken. Staleness is **derived** from it against the newest date on the page, so nothing needs relabelling when a claim is re-measured |

**Three fields, not one, because folding them loses the kind.** A single "inherited"
value would say a claim is old and stop saying whether anyone ever watched it on the
wire.

**Optional `blocked`** is the other half, and the only authored part of the diagnostics
tab \u2014 what nobody could measure is not derivable from what somebody did. Each row needs
`what`, `probe` and `owner`, and the build refuses a row missing any of them: *a limit
stated without the probe that would settle it and the person who can run it is an excuse,
not a finding.*

```json
"blocked": [
  {"what": "The content of all 26 crosswalk sheets",
   "probe": "a drive.readonly grant on a role ADC, then one SELECT per sheet",
   "owner": "us \u2014 the highest-value single unblock in this estate"}
]
```

**`what` is one sentence and the ceiling is enforced, because the other three fields
exist.** A finding that needs a paragraph needs a table. `keys` carries the measurements
the claim rests on, `tables` carries the figures — `mark` is `total`, `control` or `bad` and
styles the row so the eye finds the line carrying the argument — and `open` says where to
go and look. An `open` entry with no `href` is legitimate and sometimes required: *ask
the warehouse connector for X* has no URL, and the Apps Script whose deployment URL IS
the credential must not be linked from the document describing that defect.

The `keys` block is headed **What the numbers say**. Set `"keysTitle"` on a finding to
override it — the heading was hard-coded to *Which columns do not match* until 2026-09-07,
which was true of the one atlas this skill was built from and false of most findings, and
which collided with the genuinely column-shaped **Columns it holds** once the data layer
landed.

**Every one of these renders through `textContent`, so markup arrives as characters.**
`build.py` refuses `<` in `what`, `label`, `cost`, `owner`, `fix`, `ticket`, `keysTitle`, in every
`keys` pair, and in every table cell. This is not fussiness — it shipped: on 2026-09-03 a
finding was rewritten with `<b>` around its dates and the reader was shown a paragraph
reading `<b>one fourteen-day window</b>`, through a build that reported success and an
acceptance suite that passed. Both were blind to it because both ask whether an element
EXISTS, never what it says. The brief is the exception and takes raw HTML, which is
exactly why the defect appeared in one place and not the other.

**The acceptance suite cannot see a broken panel.** `showFinding` lights the path and
then builds the body, so a throw in the table or link code leaves the diagram correctly
lit and the panel half-built — which `--check` scores as a pass. `atlas-panel.mjs` in
`~/.local/lib/browser-probes/` opens every finding and compares what is on screen against
what the data says should be, and it is falsified by injecting a row loss and an href
loss (4 and 19 findings go red respectively). Run both.

**A box on a topology is a place, and a place has an address.** Node descriptions in the
`describe` file take the same `links` array, rendered by the same helper:

```json
"sheet": {"kind": "...", "role": "...", "facts": [], "why": "...",
          "links": [{"label": "LT — KAMPANIJU PAVADINIMAI",
                     "href": "https://docs.google.com/spreadsheets/d/*",
                     "note": "needs Drive access to the client folder"}]}
```

Without it a diagram is checkable only by whoever drew it. Where a box genuinely has no
address — a step in a mechanism, a person deliberately not named, a URL that is itself
the credential — say so **in a link entry with no href** rather than leaving it blank, so
a node that later loses its address is distinguishable from one that never had one.

Picking one switches to its diagram, dims the rest to the same level a selection does,
and fills the panel with the finding plus **a button per node and per edge on the path**
— which is what turns "there is a problem" into "it is HERE". `Esc` clears it, and so
does changing tab, because a finding belongs to one diagram and a picker still reading
`F1` on another page says the highlight is somewhere on screen when it is not.

Three rules, all enforced by the build:

- **A named edge wins over an inferred one.** Lighting every edge between a finding's
  nodes would implicate hops the finding does not claim. Name edges and only those light;
  name none and the endpoint inference a selection uses still applies.
- **Ids are checked against the SPEC**, exactly like the description gate. A finding
  pointing at a node that no longer exists would light nothing and read as *not a problem
  any more*, which is the most expensive wrong answer this page can give.
- **A finding that lights nothing is refused.** It is a sentence, not a finding, and it
  belongs in the ticket.

It dims and never hides, for the reason the highlight already gives: a hidden edge
changes what the picture claims, and a reader comparing two findings would be shown two
different graphs.

**A finding whose mechanism will not fit on the overview gets its own diagram.** On the
overview a join defect is one arrow between two boxes; what makes a number believable is
what happens to ONE row, and that is a different drawing rather than a bigger one. Draw
it as a normal tab and point a second finding at it.


### A finding that appears on more than one drawing

`also` maps a diagram name to the ids a finding lights *there*, when it is not that
finding's home diagram.

```json
{"id": "F3", "diagram": "collect", "nodes": ["server-tag", "conv-api"],
 "also": {"pipeline": ["server-tag", "conv-api", "server-tag-conv-api"]}}
```

**The failure it exists to stop:** adding a whole-estate map leaves every finding
pointing at the detail diagrams and none at the map. Measured on a client atlas,
2026-09-04 — a 23-node pipeline map that not one of 22 findings could light, so the
states drawn on it were a picture the evidence could not be reached from, and the
coverage diagnostic honestly reported all 23 parts as unexamined.

Two behaviours follow. **Selecting a finding while an `also` diagram is open keeps the
reader there** and lights the path on it — otherwise the first finding somebody opens
throws them out of the map they were reading. From anywhere else the finding still
jumps to its home diagram, unchanged. And the coverage count treats a node reached
through `also` as covered, so an overview map is not reported as unexamined while every
part of it is named by a finding somewhere.

Node ids and edge ids share one list; they cannot collide inside a diagram, so each is
routed by which it turns out to be. The build refuses an `also` naming a diagram the
atlas lacks, an id that diagram lacks, an empty list, or the finding's own diagram.


