# The brief and multi-document atlases

## The brief: the one place prose is allowed a tab

Rule 1 says prose on the first screen means this is a document and it has failed. That
stands for an atlas somebody navigates repeatedly. **For an audit it is reversed: the
brief is the FIRST tab and the default, and the diagrams follow it.** Changed on
2026-09-04 at the operator's instruction, and the reasoning is the cold-read rule — a
reader who lands on a drawing they have never seen has to reconstruct what it means
before they can use it, and the brief is the only thing on the page that answers *what am
I looking at*. The cost is one extra click for a returning reader, and the brief's own
"Show me on the diagram" buttons pay it back. `build.py` emits it first; nothing in the
config selects this.

**The views live in a menu, not a row of tabs.** A row clipped three of seven at 1512px
with the scrollbar hidden; wrapping stopped the clipping and took a permanent second row
of header — 110px on a page whose whole subject is a drawing. The buttons still carry
`role=tab` and every attribute the script and `check.mjs` select them by. Nothing in the
config touches this, and adding a diagram costs no header height.

**`What we cannot see` is emitted LAST, after the diagrams,** and is not authored: it is
`diagnose()` counting the findings above it. What the page is not telling you only means
something once the reader has seen what it is.

Optional `brief` in the config. Absent, no tab appears and nothing else changes.

```json
"brief": {
  "tab": "Explained", "blurb": "What is healthy, what is not, and why",
  "title": "…", "standfirst": "<b>HTML</b> is allowed in body copy",
  "sections": [
    {"title": "What is working", "tone": "good", "intro": "…",
     "items": [{"h": "Headline", "p": "<b>Body</b>", "finding": "F7"}]},
    {"title": "What we took back", "cols": ["Claimed", "Held up"], "rows": [["…", "…"]]}
  ]
}
```

Three shapes only — a lede, a list of items, a table. A fourth would be an invitation to
rebuild the whole report in here, and the drawing is still the subject.

### More than one document, for more than one reader

`briefs` is a list and takes the same shape, each entry with its own `id`. `brief`
(singular) still works and becomes a list of one, so nothing that exists breaks.

```json
"briefs": [
  {"id": "brief",  "tab": "Explained",   "blurb": "…", "sections": [...]},
  {"id": "detail", "tab": "Full detail", "blurb": "…", "sections": [...]}
]
```

**Use it when the same findings have to be told to an outsider and to the team.** Not to
soften anything — to drop the parts a reader cannot act on. File paths, probe commands,
internal tooling and access grants are references the outside reader cannot follow, and a
reference you cannot follow reads as one you are not trusted with, which is worse than its
absence. Everything about the SUBJECT stays in both.

The first entry is the default tab. Ids must not collide with a diagram name or `gaps` —
every tab is a URL fragment and a stored preference, and the build refuses a clash.

**Sections and items are numbered automatically** — `1`, then `4.2` for the second item of
section four — and an item carrying `finding` also renders that id as a tag. Two different
references, because they answer two different questions: where this sits in *this*
document, and which finding on the *drawings* it is about. An audit gets argued over in a
room where nobody is on the same screen, and "4.2" survives that conversation while "the
bit about the join" does not.

**`finding` on an item is what makes this a tab rather than a second document.** It
renders a *Show me on the diagram* button that switches tab, dims the rest, and lights
that finding's path — so an explanation and its evidence are one click apart. The build
refuses an item pointing at a finding the atlas does not carry, and `check.mjs` drives
every one of those buttons with a real mouse and asserts the drawing actually lit.

**Say what is HEALTHY, not only what is broken.** A brief that lists only faults gives a
reader no sense of proportion and quietly overstates every one of them — and on a review
the working controls are usually what make the faults *provable* in the first place. Give
the good news its own section, first, with the same evidence standard as the bad.

**Not every tab is a drawing, so the script has to ask.** `order` still lists only the
diagrams, which keeps the wheel, drag and zoom wiring off the brief for free; the paths
driven by the *tab* — fit, home, the panel, the hash, the font re-fit — go through
`isDiagram(name)`. The plate scrolls inside itself; the page still never does, and the
suite asserts that.


