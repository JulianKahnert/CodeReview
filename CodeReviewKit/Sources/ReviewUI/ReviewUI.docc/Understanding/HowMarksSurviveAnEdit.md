# How marks survive an edit

Why marks outlive the app, and why a hunk you had ticked off comes back untouched after you edit it.

On a local repository the app keeps no marks of its own. A mark **is** a staged region in git's index,
and the checkbox is a reading of that index rather than a memory of a keystroke. There is no
database, no sidecar file, and nothing that could fall out of step with the repository.

Two consequences follow from that one fact, and they feel like opposites.

## They survive the app

Quitting, crashing and relaunching change nothing, because the marks were never the app's to keep.
Neither does closing the window: the next review of that repository opens with everything still
ticked.

It works in both directions. Staging something in a terminal shows up in the review as a mark, and
marking something in the review shows up in `git status`. The review and the shell are looking at
the same thing, which is also why a review that reaches its last hunk has assembled the commit on
the way (<doc:MarksAndProgress>).

## They do not survive the text changing

Edit a hunk you had already marked and its checkbox clears. The mark recorded a region of text; the
text is now different, so the index no longer holds what is on screen, and the honest reading is
untouched.

The answer is per hunk, not per file: the hunk you changed resets, its neighbours keep their marks.
It makes no difference who made the change — you in the review, your editor in another window, or a
script (<doc:KeepingTheReviewUpToDate>).

This is not the app forgetting. The judgment was about text that no longer exists, and a checkbox
that stayed filled would claim a piece of code had been read when what is there now has not been.
Looking at it again is the point.

The same logic covers content staged somewhere no change of yours sits: it makes the hunk read
untouched rather than hiding inside a partial tick, and dealing with the hunk clears it.

## A pull request has no index

There the state is GitHub's own per-file **Viewed** checkbox, and the app shows whatever the host
holds the next time it reads. A checkbox cleared in the browser is cleared here too — the server's
word outranks anything the session believed.

The app does not decide what a changed file does to that checkbox: GitHub does, and the review
reports it. The one thing it keeps for itself here is which parts of a not-yet-finished file you
have ticked — down to a single line — because the host has nowhere to put that, and it lasts only
until you quit (<doc:WhyFilesCompleteThemselves>). See <doc:LocalRepositoriesAndPullRequests>.
