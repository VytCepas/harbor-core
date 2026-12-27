# Sizing and ceilings

## Sizing: three levers, and two of them are traps

**1 · Fit the box to the drawing.** archify sizes the viewBox from the authored
layout, not from what is drawn — measured **15–21% empty on all four diagrams**.
`atlas.js` re-fits each viewBox to the real content bbox. Two details make it
right: `getBBox` returns zeroes inside `display:none`, so a plate is measured only
once **visible**; and text extents depend on the font that loaded, so it re-fits
after `document.fonts.ready`.

**2 · Widening `meta.viewBox` alone makes it WORSE, and reports success.** archify
keeps a fixed lane pitch, so a wider box leaves the participants clustered at the
left while only the segment FRAMES grow. Every fitted-box metric improves — this
one went from "65%" to "91%" — while the drawing got emptier. **`meta.column_fit:
"spread"` is the switch** that makes lane pitch follow the viewBox
(`renderers/sequence/render-sequence.mjs`, the `? :` at lines 35 and 38). Both
move together or neither does.

**The metric that caught it: measure the COMPONENT span, not the fitted box.**
`max(right) - min(left)` over `[data-node-id]`, as a fraction of the drawn width.
A frame can grow without a single component moving; components cannot.

    admission, before          65% of stage, components spanning 62% of the drawing
    viewBox widened alone     "91% of stage", components spanning 62%   <- the lie
    + column_fit: spread       90% of stage, components spanning 97%

**3 · Participant order changes travel, not the box.** Total message travel —
sum of `|column(from) - column(to)|` — is worth minimising over all orders
(7 participants is 5,040, brute force is instant). It shortens arrows and reduces
crossing. It does **not** change the aspect, because the box is declared, not
derived. Optimise travel subject to keeping column order roughly the order
participants first speak, or the pure optimum will park a participant that first
appears at step 6 in column 0.

## Ceilings, enforced

An advisory ceiling is not a ceiling. `build.py` refuses to build:

| field | limit | is |
|---|---|---|
| `kind` | 4 words | what class of thing this is |
| `role` | 12 words | what it does, one line |
| `facts` | 3-word label, 8-word value, 4 rows | the scannable half |
| `why` | 26 words | the one non-obvious reason |
| `sources` | 6 paths, no spaces | the files it lives in |

Plus **description drift**: every component in the spec must be described and
every description must match a component.

All of it was falsified when written — control passes, ten planted defects go
red, and the boundaries are exact (8-word fact value passes, 9 refused; 6 source
files pass, 7 refused). Re-falsify after editing; a gate nobody has watched fail
is a gate nobody knows works.

**Check `sources` against the branch, not the disk** —
`git ls-tree -r --name-only main`. A file that exists only in your worktree links
to a 404 for everyone else.


