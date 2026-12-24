# The data layer and archify edge occlusion

## The data layer: which columns actually move

`facts` says what a component IS. **`fields` says which named columns, parameters or keys
move through it** — and those are different questions. A reader chasing a column is not
reading prose; they are scanning for a name, so it renders as a name/type/meaning grid,
open by default, immediately below `Carries`. It is the one thing on the panel the drawing
genuinely cannot show.

```json
"hit": {"kind": "...", "role": "...", "facts": [], "why": "...",
        "fields": [["en", "string", "event name; 40-character ceiling"],
                   ["ep.*", "string", "string parameters; 100-character ceiling"],
                   ["gcs", "string", "consent state; G100 denied, G111 granted"]]}
```

**Relationships carry columns too, and that is usually the more interesting half** — a node
holds a schema, an edge says which part of it crossed. They live under a reserved `_edges`
key per diagram, keyed by the edge id the spec declares:

```json
"analytics": {
  "_edges": {"params-reg": {"fields": [["parameterName", "string",
              "the join between what is sent and what is queryable"]]}},
  "hit": { ... }, "params": { ... }
}
```

Keys beginning with `_` are exempt from the description-drift gate — without that, the gate
reads `_edges` as a description of a node that does not exist, which is the error it was
built to catch aimed at itself. **`_edges` ids are checked against the SPEC** exactly like
node descriptions: an entry naming an edge the drawing no longer has would render nothing
and read as *"this relationship carries no columns"*, the same expensive wrong answer a
dangling finding gives.

| field | limit | is |
|---|---|---|
| `fields` rows | 12 | longer is a schema dump, and belongs in the repo |
| field `name` | 3 words | an identifier, not a phrase |
| field `type` | 3 words | `string`, `cookie`, `hashed`, `low card`, `absent` |
| field `note` | 12 words | the only place a column's meaning fits, so it gets the most |

Duplicated names, rows that are not exactly `[name, type, note]`, empty names and `<` are
all refused. **Falsified 2026-09-07: control green, thirteen planted defects red, three
boundaries exact (12 rows pass / 13 refused, 3-word name passes / 4 refused, 12-word note
passes / 13 refused), and both directions of the drift gate still fire.** Re-falsify after
editing this.

**A node whose edges carry columns says so in the `Carries` list** — a `N cols` badge per
row — and those rows are **clickable**, opening that edge's panel. That is not a
convenience. It is the only reliable way to reach an edge whose stroke is covered.

### Two sharp edges, both measured

- **A standalone em dash counts as a word**, because the ceiling is `len(value.split())`.
  `"no request — drawn only to be counted"` is one word longer than it reads. Use a
  semicolon inside a field note.
- **`<` is refused in a field, so an angle-bracket placeholder cannot be a column name.**
  `_ga_<id>` is a natural way to write a cookie family and the gate cannot distinguish it
  from `<b>`. Write `_ga_*`. Narrowing the guard does not help — `<id>` matches every
  pattern `<b>` does.

### archify does not check edge-over-edge occlusion

Its `clean-flow` validator refuses an edge crossing an unrelated **node** and refuses
overlapping **labels**, both with exact suggested coordinates — which is what makes
authoring a dense dataflow tractable. It does **not** check whether one edge lies on top of
another. Measured on a client atlas 2026-09-07: two edges leaving the same node ran
nearly parallel, and the upper one covered the lower along **12 of 21 sampled points**, so
clicking the lower edge was impossible at any point on its own stroke. Separately, an
edge's own label can swallow a click at the exact midpoint — the most obvious gesture a
reader has.

Neither is caught by the build, and neither is caught by `--check`. **The mitigation is the
clickable `Carries` row**, which reaches any edge from either endpoint. When probing edges
from Node, aim at `getPointAtLength(total * f)` mapped through `getScreenCTM()` and try
several `f` — the bounding-box centre of a diagonal path is empty space, so
`page.click()` on an edge lands on the canvas and silently opens nothing.


