# Comment on a pull request

Reading a pull request's remarks, answering them, suggesting a change, and ending the review.

Everything on this page is a pull request only. `c` and `r` are not bound at all over a local repository,
⌘⏎ means only *keep what I am typing* there, and `i` and `t` edit the file instead —
<doc:EditingWhileReviewing>.

| Key | What it does |
|---|---|
| `c` | show the comments on this file |
| `i` | comment on the hunk, or reply to the comment under the cursor — on a file row, comment on the file |
| `t` | comment on the hunk, prose alone — on a file row, comment on the file |
| `r` | show only what has changed since your last review |
| ⌘⏎ | keep what you have typed — or, with nothing open, open the verdict card, and send the review from its comment box |
| `Esc` | throw away what you have typed, or close what is open — out of the verdict card's comment box it keeps what you wrote |

## Read what is already there

1. Press `c`. The file's comments open as a popover, anchored at the line the first one is about.
2. Press `j` or `k` to step through them. The popover re-anchors and brings each line into view.
3. Press `Esc` to close it.

The list is that one file's. `j` past the last thread stops rather than rolling into the next file.
A file with nothing on it still answers — **No comments on this file.**

Each entry carries its author, when it was written, and the remark. A reply sits indented under
what it answers, and the entry under the cursor is marked down its leading edge.

The list is as tall as it needs to be, up to a limit, and **a long discussion scrolls inside it**
rather than growing the popover off the screen — the same answer the composer gives a long remark
below. A file with two short threads still gets a card only as tall as those two threads.

While the popover is up almost every other key is silent, the half-page scroll included. It also
closes by itself when what is in it goes away — you select another file, or an update arrives in
which those threads are gone.

## Find the files that have comments

There is no hint-bar chip for `c`. What tells you is the review itself — a speech bubble, with the
count beside it wherever there is room for one:

- as a bubble in the gutter beside every commented line the diff renders;
- on every hunk banner that holds threads;
- on every file row in the tree;
- and on the jump bar above the diff, for the file you are reading.

The bubble on a line and the chip on the jump bar are also buttons, and neither ever closes the
layer: the jump bar's opens the file's list, and **a line's bubble opens the remark it hangs on** — the one
thing the keyboard has no way to say, since `c` opens the file's list at its first comment and `j`
walks from there. Where a line carries two, the bubble opens the live one rather than a settled one,
which is where `j` starts too. Clicking either again leaves the remark up rather than closing
it — `c` and `Esc` are what close the layer — and while you are writing a comment neither does
anything, so a click cannot take your words away.

A marker takes a colour of its own wherever something under it is still unsent — the bubble on the
line, and the chip on the hunk banner, on the file row and on the jump bar alike. One unpublished comment is enough, including your reply to a
thread that is already on the pull request: the colour says *there is work here I have not sent*,
which is a different question from the **Draft** chip inside the popover, and that is why a published
comment can carry no chip while the marker outside is coloured.

A **resolved** thread is settled on GitHub — by a reviewer, by the author, or by an autofix that
changed the lines it was about — so a marker does not count it beside the open ones: a file with one
open thread and three resolved ones says *1*. Where every thread under a marker is resolved, the
marker counts them and reads as resolved: the bubble carries a check and steps back, on the line, on
the hunk banner, on the file row and on the jump bar alike. Something unsent under it outranks that,
for the reason above.

Three kinds of thread have no line in the diff to mark: one on the **removed** side, one the host
calls **outdated** because the lines moved under it, and one about the **file** rather than a line.
Each is still listed and counted, and none is moved to a stand-in line. Selecting one anchors the
popover at its hunk's banner.

## What the chips say

An entry carries a chip only when it has something to admit. An ordinary published comment carries
none.

| Chip | Meaning |
|---|---|
| **Draft** | yours, not published yet |
| **Resolved** | the thread is settled on GitHub |
| **Outdated** | the lines it was written against have changed |
| **Proposal** | Claude Code's, waiting for you to accept or reject it |
| **Hint** | Claude Code's note to you; it never leaves the Mac |
| **High**, **Low** | the priority Claude Code gave it |

**Proposal**, **Hint** and the priorities appear only on what Claude Code wrote, and <doc:ReviewingWithClaudeCode> covers how you accept or reject it.

The list is ordered by how much is still to answer: threads anchored in the diff first, in line
order, then the resolved ones, then the outdated ones, and last the ones about the file rather than
a line. Settled threads render dimmed. Resolution state is **shown here and not changed here**:
resolving a thread stays a job for github.com.

## Write one

1. Press `i` or `t` on the highlighted hunk — or `i` on an entry in the open popover, to answer it.
   A composer opens, headed **New comment** or **Reply**.
   From a **file row** the same two keys open one headed **Comment on the file**: the remark is about
   the whole file rather than a line in it, which is how GitHub stores it too. It carries prose
   alone — there are no lines named for a suggestion to replace — and it needs no diff, so a binary
   file and one whose patch GitHub withheld take one just the same. The keyboard moves into the diff
   as the comments popover always does.
2. Type the remark. The box is five lines tall and stays that tall: a longer comment scrolls inside
   it, so the popover cannot grow off the screen.
3. With `i`, the hunk's lines come into the composer under **Suggestion**. Edit them to propose the
   replacement, or leave them alone to send the prose by itself. Both boxes take what you typed
   verbatim — macOS's quote, dash and text substitutions are off here, whatever System Settings
   says, because a curly quote in a suggestion is a suggestion that does not compile.
4. Press ⌘⏎ to keep it on your pending review. The composer closes and your words take its place at
   the end of the list, dimmed and marked **Sending…**, until the next read brings the comment
   itself.

`Esc` throws the draft away instead and closes the card with it — at once, with no confirmation and
no second press, however long the comment. It is the same pair as the editor over a local repository
(<doc:EditingWhileReviewing>), and while the composer is open those two keys are the only ones the
review answers to: everything else is a letter being typed. A composer with no prose and untouched
lines writes nothing at all.

`i` answers whichever entry the cursor is on, including one of your own drafts. On a file with no
comments there is nothing to answer, so `i` writes the first one.

An edited suggestion becomes a block GitHub's author can apply with a click. It is checked against
the head of the branch first, so a suggestion whose lines have moved is refused rather than guessed
at. A comment that cannot be placed inside the host's own diff is posted against the file, naming
the lines it is about, rather than being dropped.

You do not have to wait for it. `Esc` and `c` both close the popover while a comment is sending, and
so does selecting another file.

If GitHub refuses a comment, your words come back into a composer with the host's own sentence above
them — and if you had already left, the popover re-opens on that file, on the thread you were
answering, to hold them. That is why leaving costs nothing.

Where the composer is not free to take them back, the refused comment stays in the list instead, with
the refusal under it — because a second comment is being written, or because you have another file's
comments open, in which case the entry says which file it was **written on**. Nothing is taken away
from you to make room: not the file you are on, and not the sentence you are typing. Such an entry is
there to be read rather than re-sent, and sending your next comment replaces it, so copy the words
out if you want to keep them.

> Note: The hint bar still labels `i` as *edit* over a pull request. It opens a comment.

## Submit the review

1. Press ⌘⏎ with nothing open. The **Submit Review** card comes up over the dimmed panes.
2. Press `j` or `k`, or click a row, to choose **Approve**, **Request changes** or **Comment**.
3. Click the box under the rows and write a comment, which goes to GitHub with the verdict.
   **Comment** needs one; **Approve** and **Request changes** do not.
4. Press `↩` or **Submit** to send — ⌘⏎ while you are writing in the box — and `Esc` or **Cancel**
   to go back.

The same key saves while something is being typed, so the card cannot come up over a half-written
comment: publishing a review is never one keystroke away from a draft.

**Nothing is published until you do this.** Everything written before it sits on your pending review
— which is GitHub's own state, so quitting the app does not lose a draft.

## Marks here

`Space` writes GitHub's per-file **Viewed** checkbox, and reads it: a file you tick off shows as
viewed on the pull request, and a file already viewed there opens viewed here.

GitHub holds that state per file, so everything finer — a hunk, a run, a single line — is credited
for this session above it, and every one of those marks stays put while you keep reviewing.

- The file flips on GitHub once its last change line is credited, and un-flips the moment any part
  of it is taken back.
- GitHub's word outranks the session's: a checkbox cleared in the browser clears the credit here
  too.
- A relaunch keeps the file-level marks and forgets everything below the file.

Why partial credit never rounds up to a ticked file: <doc:WhyFilesCompleteThemselves>.

## See only what is new

Press `r` to switch between the whole pull request and the changes since your last review, and `r`
again to go back.

It asks the host a different question rather than hiding rows on screen, so marks, comments and
context all follow. Where there is no earlier review of yours to measure from — or the commit it
was left at is gone after a force-push — the range falls back to the whole pull request and a
banner says so: <doc:LocalRepositoriesAndPullRequests>.
