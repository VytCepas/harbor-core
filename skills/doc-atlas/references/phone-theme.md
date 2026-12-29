# On a phone; light theme and width

## On a phone

Measured on a 390×844 viewport, because "responsive" is a claim and a viewport is a
number.

**The header was four stacked rows — 186px of an 844px screen, 22% of the device, before
a pixel of the drawing.** Brand, view menu, search and the findings picker each took a
full row. Search and findings are both occasional and the view menu is not, so the two
occasional ones go behind one button below 760px and the bar returns to a single row.
Measured 186px → 55px, and the canvas grew 647px → 778px.

**Pinch-to-zoom is implemented here, not inherited.** The canvas sets
`touch-action:none` so a one-finger drag pans the drawing instead of scrolling the page —
which also disables the browser's own pinch. Without a handler a phone could pan a
drawing it had no way to magnify, leaving two 28px corner buttons as the only zoom. A
wide architecture diagram renders about 250px across at that width, which is legible to
nobody. Two pointers now zoom about their midpoint, re-based every frame so the gesture
stays anchored to the fingers.

Touch targets in the zoom cluster are 2.4rem minimum. A 28px control is a miss.

**Check both, and check them by measuring.** A screenshot at desktop width will not show
any of this, and a window resize may be silently ignored by a maximised window — the
reliable harness is a same-origin iframe at the target size, which gives the media
queries a real viewport. Delete it afterwards; it is not part of the deliverable.


## Light by default, and the width goes sideways

**Light is the starting theme, not the system setting.** An audit is read once, by people
who did not choose its theme, mostly on a machine set to dark for editors rather than for
long-form prose. A stored choice always wins, and the toggle is one click for anyone who
disagrees.

Verified in light at 1512px, because a theme claim closes on an image somebody looked at:
node type colours stay distinct, every state tag is legible, and the focus dim measures
**0.34** against **1.0** for a lit node — the highlight survives the palette, which is the
thing that broke last time and in one theme only.

**A document tab gets the whole stage.** The inspector has nothing to put in it beside
prose, and an empty 22rem panel was exactly the width the text was missing. Measured 736px
→ 1088px.

**Extra width goes to a side heading, never to a longer line.** Widening the measure is
the obvious move and the wrong one — 68rem is about 128 characters, well past where the
eye loses the return sweep. Instead the heading and its reference sit in their own 15rem
column with the body beside them at a readable 40rem, which uses the space AND turns the
headings into a column that can be scanned without reading the prose.

