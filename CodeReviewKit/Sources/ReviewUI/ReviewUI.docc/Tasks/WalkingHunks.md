# Walk the hunks

Stepping through a file's changes one hunk at a time, and on into the next file.

Hunk-mode is the diff pane holding the keys. Exactly one hunk is highlighted, always — the
highlight is your place in the review.

## Steps

1. From the file list, press `l`, `→` or `↩` to cross into the diff.
2. Press `j` or `↓` for the next hunk, `k` or `↑` for the previous one.
3. Press `Esc`, `h` or `←` to go back to the file list.

Motion is **continuous**. Past a file's last hunk the highlight rolls into the next file's first,
and the file list follows; past the first, back into the previous file's last. It never wraps
inside a file, and it never jumps back to the top of the tree.

From a highlighted hunk, `l` or `→` goes one ring further in, to its lines
(<doc:StagingLineByLine>). A file that is folded shut opens first.

## The hunk you move to is the hunk you see

Landing on a hunk puts it at the **top edge** of the pane, so its opening lines are the first thing
you read. That holds for a hunk taller than the pane, and across a file boundary.

Folding re-aims the pane the same way: the banner that stays behind goes back to the top edge, so a
run of marks reads as one steady walk down the file. Marking and folding are on
<doc:MarkingWhatYouHaveRead>.

To move the pane without moving the highlight, see <doc:ReadingAroundAChange>.

## What the banner says

Every hunk opens with a banner, and the banner is what a mark acts on. It carries:

- the line range, in git's own `@@ -12,5 +12,6 @@` form;
- the section the change sits in, where git can name one — the enclosing function, the heading
  above it;
- a marker for the comments inside the hunk, on a pull request;
- the checkbox.

The banner is the one part of a hunk that a folded file still shows.

## On a pull request

Identical. The hunks are the host's, and the keys and the motion are the same.

One shape has no hunks to walk: a file whose change GitHub did not send the text of. The pane reads
**No text diff from GitHub**, and the file is marked as one unit instead of hunk by hunk. What a
host can withhold, and how the review says so, is in <doc:LocalRepositoriesAndPullRequests>.
