# Exposure layer, reach layer and kind

## The exposure layer: was anybody looking

`facts` says what a part IS and `fields` says what moves through it. Neither answers the
question an audit reader asks second, and it is the question that decides who has to be
told: **was this defect SEEN, or did it disappear?**

Those are different incidents. A wrong number on a scorecard was read and believed by
somebody who then made a decision. A metric that rendered as zero was also read and
believed — as *no spend* — which is worse, because nothing about a zero says "broken". And
a metric no surface renders at all was never seen by anyone, so the fix restores data that
will change no screen until somebody builds a tile. Collapsing all three into the word
*affected* throws away the only distinction a person can act on.

So the state is a **closed enum**, not prose. Five values a reader runs down one column:

| state | means |
|---|---|
| `visible` | a wrong number was displayed, and somebody could have read it |
| `silent` | displayed, but as a zero or blank that reads as legitimate |
| `absent` | no surface renders it at all, so the defect had nowhere to show |
| `clean` | displayed and correct — the control that makes the others provable |
| `unknown` | nobody can say from here, and saying so beats guessing |

```json
"i1": {"kind": "…", "role": "…", "facts": [], "why": "…",
       "exposure": [["overview scorecards", "visible", "revenue read 4.8x high through June"],
                    ["cost tiles", "silent", "showed zero; reads as no spend, not as broken"],
                    ["impressions", "absent", "no client surface renders this column"],
                    ["Danbalt revenue", "clean", "unchanged to the cent across the fix"]]}
```

| field | limit | is |
|---|---|---|
| `exposure` rows | 8 | past this it is an inventory of surfaces, not a claim |
| `surface` | 4 words | where a person was looking, held as tight as a field name |
| `state` | the enum above | free text here lets "affected" back in |
| `note` | 12 words | the only place the difference between the states fits |

**It is optional and absent it changes nothing**, which is not politeness — a required
field would have made this skill refuse the four atlases it was derived from. Verified by
rebuilding the MCP estate example against the new build: 4 drawings, 30 parts, exit 0,
unchanged.

**Why this is per-NODE and findings are per-PATH.** A finding says *there is a defect and
it runs through here*; exposure says *and this is the screen it reached*. One defect
usually has one path and several exposures with different states — which is exactly the
shape that a single severity cannot carry.

**Falsified 2026-09-09: 19 cases, control green on both a normal block and one using every
enum value, ten planted defects red (nine rows, two-item and four-item rows, a row that is
not a list, an empty surface, a duplicated surface, a bogus state, a capitalised state, and
`<` in both a note and a surface), and three boundaries exact — 8 rows pass / 9 refused,
4-word surface passes / 5 refused, 12-word note passes / 13 refused.** Re-falsify after
editing this; the harness is a dozen lines and rebuilding it costs less than trusting it.

## The reach layer: how far it gets, and who ends up reading it

**Where a defect IS and how far its consequence TRAVELS are two paths, and a drawing that
paints only the first answers the wrong question.** A reader asks "where is it" once, and
"who ends up reading this" every single time — because that is the question that decides
whether the client has to be told today. Measured on a client atlas 2026-09-10: a wrong tag
and the weekly report that inherited it were lit in the same colour, so the two things the
reader most needed to tell apart were the one pair the drawing could not distinguish.

`reach` sits on the **finding**, beside `nodes` and `edges`:

```json
"reach": {"audience": ["client", "platform"],
          "note": "The ad platform bids on it, and the Video CPA in our report inherits it",
          "nodes": ["dts", "ds", "marts", "report"],
          "edges": ["adsrc-dts", "marts-report"]}
```

**`audience` is a closed enum for the same reason `exposure`'s state is** — free text lets
*affected* back in, and *affected* is precisely the word that hides whether anyone saw it.
Four values, because they are the four different conversations:

| value | means | what it costs you |
|---|---|---|
| `client` | a number the client reads, or a decision they make, is wrong | a message today |
| `platform` | an ad platform receives, records or optimises on a wrong value | money, continuously |
| `agency` | only our own internal view is wrong; the client never sees it | a ticket |
| `nobody` | no surface renders it yet, so the consequence is latent | a note, and no alarm |

A list, widest first, because *client + platform* is the commonest real answer — though
not the most common: on one client's atlas, 25 findings of 35 name `client` and only 12 name `platform`,
because most tag-layer privacy and security defects have no platform audience at all.
**`nobody` cannot share the row with another value** — it is the absence of an audience, and a chip
strip reading `CLIENT · NOBODY` prints the two answers a reader has to choose between as
if both were true.

| field | limit | is |
|---|---|---|
| `audience` | 1–4, from the enum, no repeats | who ends up reading it |
| `note` | 16 words, required | what they actually see — the sentence the enum cannot carry |
| `nodes` / `edges` | ids on the finding's own diagram | how far, as a path |

**The two ceilings that matter are the enum and the note together.** A chip with no
sentence is the *affected* this field exists to replace; a sentence with no chip is prose
nobody can scan down a column. The build refuses either alone.

### The highlight is the point, and it is a THIRD state

**The cause is RED and the consequence is YELLOW**, set 2026-09-10: `--cause` on
`.lit.cause` at opacity 1, `--effect` on `.reach` at `.82` with a wider doubled halo, and
`--dim` for everything else.

**`.cause` is a class ON TOP of `.lit`, and that seam is load-bearing.** `light()` is
called from three places — a node click, an edge click, and a finding — and all three used
`.lit`. Painting `.lit` red would have told a reader that every healthy box they clicked
was broken. So an ordinary selection keeps `--accent` and only a finding adds `.cause`.

**Four separable channels, because any one alone fails somewhere real.** Red against
yellow is a weaker HUE pair than the blue/amber it replaced — both are warm, and a
protanope or deuteranope loses much of the difference — so the tokens are picked far apart
in LUMINANCE instead: light `#c0271d` against `#b58900`, dark `#ff7a6e` against `#ffd75f`.
That pair separates on brightness alone, which is what survives greyscale and the common
colour blindnesses. The opacity ordering `dim < reach < cause` is the third channel and
the doubled halo width the fourth. **Measured in both themes 2026-09-10:** light
`.34 < .82 < 1`, dark `.44 < .82 < 1`, cause and effect filters distinct, nothing carrying
both classes, and an ordinary click still resolving to `--accent` rather than to red.

**The legend is the two panel headings**, each coloured to match its own halo — *Where it
happens* in `--cause`, *How far it reaches* in `--effect`. A key in the corner is the
one part nobody looks at; a heading the reader is already reading is free.

**Reach ids do not travel with `also`.** They are home-diagram ids, so the second halo is
drawn only on the finding's own diagram and the panel says which tab that is. Painting a
home id on a foreign drawing would either miss silently or hit an unrelated box that
happens to share a name.

### Two sharp edges, both measured

- **An id cannot be in both paths, and the build refuses it** — one box in two colours
  teaches the reader that the distinction is decorative.
- **The declared path is not the whole lit path.** A finding that names no `edges` has them
  **inferred** from its nodes by `light()`, so a `reach.edges` running between two of the
  finding's own nodes gets both halos while the config looks clean. Found by this feature's
  own browser assertion on the first config that used it. The build now mirrors that
  inference and refuses it; if the defect is on that arrow, declare it in `edges`.

**Optional in the build, required by the audit.** Absent, nothing changes and every earlier
atlas still builds — the same call `exposure` made, and for the same reason. What makes it
mandatory is `measurement-audit`, which is the layer that governs what an audit must
produce rather than what a page can render.

**How it composes with `exposure`.** They answer different halves and are not
interchangeable: `reach` is per-FINDING and says *how far this defect travels and who reads
it*; `exposure` is per-NODE and says *what that particular screen showed* — a wrong number,
a believable zero, or nothing at all. Use `reach` on every finding; add `exposure` to a node
when the same defect hit several surfaces in different states.

**Falsified 2026-09-10: 28 cases. Nine controls green** — including the whole shipped client
config unmodified, `nobody` alone, three audiences, and a 16-word note — **nineteen planted
defects red**, and the note boundary exact at 16 passing / 17 refused. The browser assertion
was driven red by deleting the highlight from a copy of the built page: 25 `reach unlit`
against zero on the pristine one. Re-falsify after editing this.

## `kind`: a proposal is not a weak fact

**An audit carries two sorts of item and only one of them is a fault.** Rendered on one
axis, a tracked improvement reads as a defect whose severity happens to be low — which is
how somebody's owned work comes to look like a passing request. Measured on a client atlas
2026-09-10: six improvements sat in a brief section as prose, with no id, no owner, and no
entry in the picker; nothing on the page said who had put them there.

`kind` is a second axis on the finding, defaulting to `defect`:

| kind | means | its `status` vocabulary |
|---|---|---|
| `defect` | something is wrong now | `confirmed` `understated` `overstated` `reframed` `lead` |
| `improvement` | nothing is wrong; this would make it better | `proposed` |

**The two vocabularies do not mix, and the build cross-checks them.** A defect cannot be
`proposed` — it either holds or it is graded — and an improvement cannot be `confirmed`,
because there is no measurement of a thing nobody has done. Without that cross-check the
enum is decoration and the axis it was added to separate collapses again.

**Why `kind` rather than a sixth `status`.** `status` answers *how well is this known*. A
proposal is not a weaker fact, so putting `proposed` in that column asks the reader to
compare it with `confirmed` on an axis it does not sit on. Two fields, two questions, both
columns still scannable.

### The halos keep their meaning; the words change

Red is always the thing you would act on, yellow always what lies downstream of it. So the
same two highlights serve both kinds and the panel relabels them:

| | defect | improvement |
|---|---|---|
| red path | Where it happens | Where it would change |
| yellow path | How far it reaches | What it would improve |
| `reach.note` | They see | Who gains |

**A third highlight was the alternative and is the wrong one** — three is where a legend
stops being readable off the headings, which is the whole reason the legend lives in them.
`reach.audience` needs no new values either: the same four answer *who gains* when read
from the other side.

**Grouping is array order.** The picker is emitted in the order the findings array carries,
so sorting `kind` first and severity second is what puts improvements in their own block
after the defects. Prefix the label `IMPROVEMENT · ` as well — the picker is the one
surface where all three groups are adjacent.

**Falsified 2026-09-10: 12 cases. Four controls green** — no `kind` at all, `defect` with
two different grades, `improvement` with `proposed` — **eight planted defects red**,
including every crossed vocabulary in both directions and a `kind` that was capitalised.
The twelfth case found a real bug: an unhashable `kind` raised `TypeError` past the
membership test and killed the build with a traceback instead of the named refusal every
other gate gives. Fixed, and the type check is why. Re-falsify after editing this.


