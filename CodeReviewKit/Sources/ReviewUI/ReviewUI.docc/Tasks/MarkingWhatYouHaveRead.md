# Mark what you have read

Ticking off a hunk or a whole file, and watching the review count itself down.

A mark is your "dealt with". It is what turns a long diff into a list that gets shorter.

## Steps

1. In hunk-mode, press `Space` on the highlighted hunk. It folds to its banner, its checkbox
   fills, and the highlight steps on to the next hunk — see *Move on after marking* below, and
   how to turn that off.
2. `Space` takes a mark back on the hunk the highlight is on. With *Move on after marking* on,
   the highlight has already moved past it — press `k` first, then `Space`.
3. In file-mode, press `Space` on a file row to mark the whole file at once.

Marking is the same gesture everywhere. What it writes depends on what you are reviewing — see
below.

## Move on after marking

Settings ▸ Navigation ▸ **Move on after marking** makes `Space` step on: to the next file in
file-mode, the next hunk in hunk-mode, the next line in line-mode. It ships on; turn it off there
to have `Space` mark in place instead.

The step is exactly one `j`. It stops at the end of the review rather than wrapping, it stays
inside the hunk in line-mode, and it does not skip what you have already marked.

To look again where you are, fold instead — see *Fold without marking* below.

Settings ▸ Appearance ▸ **Show animations** turns the app's motion off: the hunk folds, the
checkmark appears and the pane moves with no curve.
macOS's own Reduce Motion turns it off for you.

## Fold without marking

Press `↩` in hunk-mode. The hunk folds or unfolds and its mark is untouched: a way to collapse
noise, or to re-open something you have already ticked off.

Marking and folding look alike on screen and are not the same thing. Only `Space` records
judgment.

## Files complete themselves

Mark every hunk of a file and the file ticks itself off. There is no separate "done" step, and
nothing asks you to confirm it.

The file list's title band counts that: `7/12` beside a bar — files viewed over files changed.

Going back into a file you have finished re-opens all its lines for a second read, with every mark
still in place. Looking again is not a change of mind.

## When a mark does not take

A mark is a write, so nothing flips until the write is confirmed. If it is refused the checkbox
stays where it was and a banner says **The mark was not recorded**, with the reason beside it.
Which paths refuse a mark, and why, is in <doc:MarksAndProgress>.

A **residue** row — content staged and then reverted on disk — carries no checkbox, but `Space` on it stages
the revert: the index takes the version on disk, so the staged content stays out of your
commit.

## What a mark writes

| Reviewing | A mark is |
|---|---|
| A local repository | the change staged in git's own index — a viewed hunk is a staged hunk |
| A pull request | GitHub's per-file **Viewed** checkbox |

Locally that means the review assembles the commit as it goes, and that marks survive quitting the
app because they were never the app's to keep: <doc:MarksAndProgress>.

On a pull request only whole files reach the host. Marking one hunk of three is yours alone until
the other two follow, and taking any part of a file back un-ticks it on GitHub straight away —
<doc:CommentingOnAPullRequest>.

To take less than a hunk, see <doc:StagingLineByLine>.
