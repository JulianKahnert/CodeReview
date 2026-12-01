# Reopen a recent review

Getting back to a review from the chooser the app opens on.

The app opens on the chooser and resumes nothing by itself. Every review starts with you picking
one.

It is a welcome window in the shape Xcode's is: what the app is on the left — its icon, its name, its
version, and the two ways in — and what it has been pointed at on the right.

## Steps

1. Find the review under **Recent**. Newest first, twenty rows at most. The chooser opens with the
   keyboard in its list and its top row highlighted — on first launch, and every time `Esc` puts a
   window back on it — so `j` and `k` move at once. While nothing has been moved yet, rows arriving
   above take the highlight with them, so it stays on the top row.
2. Open it: **click** the row once, or with the keyboard, `l`, `→` or `↩`.

| Key | Also | What it does |
|---|---|---|
| `j` | `↓` | the next row |
| `k` | `↑` | the previous row |
| `l` | `→`, `↩` | open the highlighted row |
| `o` | | open the highlighted pull request on GitHub |

`j` and `k` walk **Your Turn**, **Waiting** and **Recent** as one list, passing over headers and
placeholders. `h` and `←` do nothing here: the chooser is as far out as the app goes. `Tab` never
stops on the owner pop-up; the keyboard stays in the list.

The review claims the keyboard as it appears, so `hjkl` work at once and no click into a pane is
needed. A pull-request row's context menu has one item, **Open on GitHub** (`o`), which opens its
page in your browser; a local repository's row has no menu, and `o` does nothing on it.

## Leaving a review

From the file list, `Esc` leaves the review and puts the window back on this list. See <doc:Keymap>
and <doc:TheThreeModes>. The review you left is at the top of **Recent**.

## What the rows say

Each group's title sits as a header above its card, without a count. Once a group has an answer it
always keeps its header; with nothing in it, its card holds one dimmed line instead of rows —
**Your Turn** *Nothing needs you right now*, **Waiting** *Nothing is waiting on someone else*,
**Recent** *No reviews opened yet*. Where there is no answer at all — no token, no network — **Your
Turn** and **Waiting** are not there (<doc:OpeningAPullRequest>).

The highlighted row is tinted inside its own slice of the card, following the card's rounded corners,
with its bar left as it is.

Every row in the chooser is the same pull-request row, whichever group it is in: a name in the text
colour, the title beside it, a dimmed line under them, and the date at the trailing edge.
**Recent** does not keep a row style of its own — a pull request reads the same wherever the chooser
lists it, and a local repository takes the same row with nothing beside its name.

| Kind | Name | Beside it | Below it |
|---|---|---|---|
| A local repository | the folder's name | nothing | the folder it sits in |
| A pull request | `name#123` | the pull request's own title | where it stands: *Open into main*, *Draft into main*, *Merged into main*, *Closed without merging* |
| A pull request the host did not answer for | `name#123` | nothing | `owner/name` |

A straight bar runs down the leading edge of every row, in GitHub's own four colours for the state
the pull request is in — grey for a draft, green for open, purple for merged, red for closed — and
in blue for a local repository. A legend under the cards names the five, the last as *Local*. The
bars of neighbouring rows meet as one edge, and only the card's corners round them.

The chooser asks the host about every one of its pull-request rows together, once it is on screen,
so their titles and colours arrive at once rather than trickling in one row at a time. Where there
is no token, where the host refused, or where one row's own address could no longer be resolved,
that row has no title and no bar — no colour pretends to know a state the host did not give
(<doc:ReadingThePullRequestInfo>).

Every row is dated by when it was last opened, in your own wording — "2 hours ago", "yesterday".
Opening a review again moves its row to the top rather than adding a second one. Above **Recent**
sit **Your Turn** and **Waiting**, when there is a token to fetch them with:
<doc:OpeningAPullRequest>.

The list is the one thing every window shares. A repository opened in one window heads the list the
next window offers, which is what makes ⌘N and a click the ordinary way to a second review —
<doc:WorkingInSeveralWindows>.

On a first launch **Recent** offers the example repository in place of its placeholder:
<doc:OpeningALocalRepository>.

## Showing one owner

Under the app's name and version sits a pop-up that shows one owner — the GitHub account a repository
belongs to — at a time. It offers **All** and every owner the chooser has rows
for, sorted by name; there is nothing to set up. Pick an owner and **Your Turn**, **Waiting** and
**Recent** keep only that owner's rows — your own pull requests and review requests alike; **All** shows everything again. A group the choice empties
keeps its header, and its card reads **Nothing from** *owner*.

A pull request belongs to the owner in its address. A local repository belongs to the owner its `origin`
remote names on GitHub; one without such a remote has no owner, and only **All** lists it.

The choice is one for the whole app: changing it in one window changes every other chooser at once,
and the app opens on it again after a relaunch. The pop-up appears once the chooser has a row with
an owner, or an owner is already chosen.

## When a row disappears

A local row carries your grant to that folder. The chooser checks them as it appears and
drops the ones whose folder is gone — a deleted worktree, most often — silently: nobody asked for
that row, so there is no refusal to report. A row can therefore be on screen for a moment before it
goes.

A row on a volume that is not mounted is left alone and not even probed. An unplugged drive is not a
deleted worktree, and its rows come back with it.

## When a row will not open

Picking a row whose grant no longer resolves drops it and says why, at the foot of the chooser:

| Message | What happened |
|---|---|
| "That repository could not be opened. It may have been moved or deleted." | The folder behind the row is no longer reachable. |
| "That worktree's repository could not be opened. It may have been moved or deleted." | The worktree is still there; the repository holding its git data is not. |

Open it again with ⌘O — see <doc:OpeningALocalRepository>.

A **pull request** row is never swept and never dropped for being unreachable: an address on the
host proves nothing either way, and a network outage must not be able to shrink the list. It does
need a token to open, so a row picked without one asks for it first
(<doc:SettingUpAGitHubToken>).

⌘R on the chooser asks for all of it again — your own pull requests, the waiting ones, and the sweep of the rows
below them. See <doc:KeepingTheReviewUpToDate>.
