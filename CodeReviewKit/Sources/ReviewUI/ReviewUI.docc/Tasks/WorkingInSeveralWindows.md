# Work in several windows

Reading two reviews at once, and why the keyboard comes back by itself.

One window is one review. Opening a review replaces whatever the window held, so a second review
means a second window.

## Steps

1. Press ⌘N, or use File ▸ New Window. The new window opens on the chooser.
2. Open a review in it — ⌘O for a repository, ⇧⌘O for a pull request.

The two reviews are independent, and they can be of different kinds: a local repository beside the pull
request it will become. The recent list is shared between windows, which is what makes ⌘N and a
click the short way to a second review (<doc:ReopeningARecentReview>).

Each window is titled after the review in it, so the Window menu tells them apart. The menu bar
acts on whichever window is in front — <doc:MenuBar>.

There is no side-by-side diff inside one window: the unified diff is the only layout, and two
windows is how two things are compared. See <doc:WhatTheAppDeliberatelyCannotDo>.

## The window keeps the shape you gave it

A review opens at the size and place it was last left at. Size a window once, put it where you want
it, and every launch after that opens there.

- With nothing remembered yet, a window opens at 1280 × 800.
- A remembered frame too small to read a diff in is opened back up to the window's minimum.
- One shape covers every review window. A second window cascades from the first at the default
  size instead of landing on top of it.

The width the divider was left at is remembered too, by the split view itself — see
<doc:WalkingTheChangedFiles>.

## Why the keys stop, and why they come back

The review takes the keyboard whenever its window becomes the one you are talking to. Appearing and
being talked to are two different moments: a window opened while the app is in the background, or a
second review opened behind the first, appears with no keyboard to claim, and claims it when it
comes forward.

The same rule covers a panel, a sheet, or the other window's review handing key status back. It
also covers the keyboard being taken *inside* the window it is already in — a click on a control, a
panel that came and went. The review claims it straight back, so `hjkl` never stop between one
keystroke and the next.

Two things outrank the claim, both of them deliberate:

- an open editor, while an insert session is typing (<doc:EditingWhileReviewing>);
- an open comment composer on a pull request (<doc:CommentingOnAPullRequest>).

Neither can have a keystroke pulled out from under it. The review takes the keys back when the
session or the composer ends.
