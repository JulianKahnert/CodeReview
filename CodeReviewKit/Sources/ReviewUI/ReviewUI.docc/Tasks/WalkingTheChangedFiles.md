# Walk the changed files

Moving through the file list on the left, and crossing from it into the diff.

The keyboard starts here — file-mode. One pane holds the keys at a time, and the file list is the
one a review opens on.

## Steps

1. Press `j` or `↓` to step down the list, `k` or `↑` to step back up. The diff pane follows at
   once, so the list is an overview rather than a step you have to take.
2. Press `l`, `→` or `↩` to cross into the diff — hunk-mode. See <doc:WalkingHunks>.
3. Press `Esc`, `h` or `←` to come back.

Motion stops at the ends of the list. Nothing in this app wraps around.

The pane holding the keys is unmistakable. The other one keeps its selected row visible but dimmed,
so you can always see where you will land when you cross back.

A file row can also be picked with the mouse — <doc:OpeningALocalRepository> says what that does.

## What a row says

Files are nested under their folders and indented, not listed as full paths. A folder chain with
nothing else in it renders on one row: `docs/api/reference`, not three rows. The list scrolls the
selected row into view by itself.

| On the row | What it is |
|---|---|
| A letter, coloured | how the file changed — added, modified, deleted, renamed, copied |
| The file's name | the name alone; the folders above it are their own rows |
| A struck-through path below it | where a renamed or copied file came from |
| A speech bubble | the file carries comments — a pull request only |
| A checkbox | how far the file is: in progress, or viewed. See <doc:MarkingWhatYouHaveRead> |

A file with nothing marked yet shows no checkbox at all.

## Show only what you have not viewed

Press `f`. The list drops every file you have already marked viewed and keeps the rest. Press `f`
again to bring them all back.

Two files stay in the list while the filter is on, so nothing disappears under your hands:

- the file you are on, whatever state it is in;
- the file your last mark completed — until you press `f` again.

A file you have only partly marked is not viewed yet, so the filter keeps it. Mark everything and
the list is down to the one file you are reading.

`f` never moves the selection. It works from the diff and from a line cursor too, and the list it
filters is the list `j` and `k` walk: past a file's last hunk the review rolls on into the next
file you have not read.

The count in the window's toolbar is unchanged — it always counts every changed file. The filter
lasts as long as the review: a window opens showing all of them.

## Find a file by name

The search field sits at the top of the file list. Press `/`, or click it, to type. Typing narrows
the list to the files whose path contains what you typed, ignoring case.

`Esc` clears the search and closes the field. `↩` closes the field too, but leaves the list
narrowed to what you typed.

The file you are on stays in the list whatever you type. When nothing matches, the list says so:
just that one row, with *No files match* under the field.

`/` and `f` work together. Narrowing by name and by viewed state both apply at once, and neither
key clears the other.

The search matches the whole path, not just the file's own name — typing `Sources` finds every
file under a `Sources` folder. It lasts as long as the review: a window opens with no query.

## Widen the list

Drag the divider between the two panes. It is the system's own, so it behaves the way every other
split view on the Mac does.

- The list stops at 160 pt and at 480 pt.
- It opens at 260 pt.
- The width **is remembered across launches**, along with the window's own size and place
  (<doc:WorkingInSeveralWindows>).

Dragging it all the way shut does not shut it: the list comes straight back. Every key the review
binds is aimed at one of the two panes, so there is no layout with one of them gone
(<doc:WhatTheAppDeliberatelyCannotDo>).

There is no key for the divider — one of the five places the pointer is still needed
(<doc:WhatTheAppDeliberatelyCannotDo>).

## On a pull request

The same list, the same keys. What fills it is the pull request's files as GitHub reports them,
which is also where the comment counts come from. A file GitHub could not send the patch for still
gets a row — see <doc:LocalRepositoriesAndPullRequests>.

`f` filters the same way there; what counts as viewed is GitHub's own **Viewed** checkbox
(<doc:MarkingWhatYouHaveRead>). The search works the same way too, over the files GitHub reports.
