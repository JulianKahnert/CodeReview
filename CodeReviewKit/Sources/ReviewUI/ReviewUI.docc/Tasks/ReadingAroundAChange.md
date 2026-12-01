# Read around a change

Seeing more of the file than the change itself, and moving a tall hunk under the highlight.

A hunk is sometimes too small to judge. Two things widen the view: more context lines around every
change, and scrolling the pane without giving up your place in the review.

## Show more context

The three buttons sit at the right-hand end of the diff pane's title band, beside the path.

1. Click **Widen the diff context** to add one line either side of every change.
2. Click **Narrow the diff context** to take one back.
3. Click **Show the entire file** to see every line of the file, changed or not.

Each button carries that wording as its tooltip. A button with nothing left to offer is disabled:
**Narrow the diff context** at one line either side, and both step buttons while the whole file is
on screen — there is no ladder to step while you are already seeing everything.

**Show the entire file** is a switch, and it shows you which way it is set: while the whole file is
on screen the button is drawn in the accent colour. Click it again to come back to three lines
either side.

| | |
|---|---|
| Where it starts | three lines either side of a change |
| How far it narrows | one line, and no further — it does not wrap round to the whole file |
| How you leave the whole file | click **Show the entire file** again — back to three lines, not to one |

The size is **one size for the whole review**, not one per file or per hunk, and it is kept between
launches: the review you open tomorrow opens at the width you left this one at.

Your hunk stays under the highlight through the change, even where the extra lines merge it into
its neighbour.

> Note: There is no keyboard shortcut for the context width. These three buttons are the only way
> to change it.

## Move a tall hunk under the highlight

1. Press `⌃j` or `⌃↓` to scroll the diff down half a pane.
2. Press `⌃k` or `⌃↑` to scroll back up.

The highlight does not move. Reading around a hunk never costs you your place in the review.

The scroll is bounded by the **pane**, not by the hunk. Past the end of a tall hunk it carries on
into the next one, and it stops at the end of the file's diff. To move the highlight itself, use
`j` and `k` — <doc:WalkingHunks>.

## On a pull request

The keys and the buttons are the same, and so is every answer above: the width is about the diff,
and the diff is the diff. **Show the entire file** toggles the same way on a pull request as it does
on a local repository, and disables the same two buttons while it is on.

Context costs something here that it does not cost locally. GitHub's own patch carries exactly three
lines either side, so leaving the width at three downloads nothing at all. **Any other width** —
narrower as well as wider — means fetching the file's own text, one download per file, kept for the
rest of the session. A large pull request pays for every width but the one it came with.

## Make the text larger

Settings ▸ Appearance ▸ **Text size** sets how large the file list and the diff are: the tree, the
path above the diff, hunk headers, the code with its line numbers, comments and the editor. Choose
Small, Default, Large or Larger. The toolbar, the hint bar and Settings keep their size. The setting
is the same for a local repository and a pull request, and every open window follows it.
