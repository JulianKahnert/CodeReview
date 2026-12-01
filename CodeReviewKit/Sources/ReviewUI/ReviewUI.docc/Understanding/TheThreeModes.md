# The three modes

Why the review has three depths, what each one is called, and what a key means inside it.

A review is one cursor that goes inward and comes out again. It starts on the list of changed files,
goes in to a file's hunks, and goes in once more to the changed lines of one hunk. Each depth is a
**mode**, and the mode decides what the same key means.

| Mode | The keyboard is on | `j` and `k` walk | A mark addresses | `i` and `t` write about |
|---|---|---|---|---|
| **file-mode** | the file list | the changed files | the whole file | the whole file |
| **hunk-mode** | the diff | the file's hunks | the highlighted hunk, or one run of it | the highlighted hunk |
| **line-mode** | a cursor inside one hunk | that hunk's changed lines, context skipped | the line under the cursor | the hunk, opening at the cursor's line |

Those three names are the only ones the app and this manual use. There are no scopes, no levels and
no selections.

The depths are entered and left one ring at a time: nothing jumps from the file list to a line, and
coming back out lands where you went in. Walking them is <doc:WalkingTheChangedFiles>,
<doc:WalkingHunks> and <doc:StagingLineByLine>.

## Why three and not one

Because judgment has three grains. Most files are dismissed whole — generated, renamed, a version
bumped. Most real reading happens a hunk at a time, which is why the hunk is the ordinary unit and
the one the highlight tracks. And some hunks are two changes tangled together, where only part
belongs in the commit.

The mark follows the depth: a file, a hunk, a run, a line. It is the same gesture at every depth,
which is what lets the grain be chosen by moving rather than by picking a tool
(ADR-009). Writing follows it the same way: `i` and `t` are about whatever the mode is
about — the file from a file row, the hunk from the diff — so there is no key to learn for
"comment on the file" (<doc:EditingWhileReviewing>, <doc:CommentingOnAPullRequest>).

## Layers are not modes

Other things open over the review: an editor, the comments popover and its composer, the verdict
card, the shortcuts overlay, the guided tour's welcome card. None of them is a fourth mode. Each is
a **layer** that stacks over whichever mode you were in, silences almost everything under it, and
hands the review back on the way out.

That is why a key can go quiet without being unbound, and why the hint bar along the bottom changes
as you go. Which layer leaves which keys live is in <doc:Keymap>.

## The same three in both kinds of review

A local repository and a pull request are read in the same three modes, with the same motion. What
changes is what a key *writes* — a mark into git's index or onto GitHub, a keystroke into a file or
into a comment. See <doc:LocalRepositoriesAndPullRequests>.
