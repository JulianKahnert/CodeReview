# Your first review

Walking a repository's uncommitted changes from the chooser to the first hunk marked viewed.

## What you need

- CodeReview, running. See <doc:Installing>.
- A git repository on this Mac with uncommitted changes in at least two files.

No such repository at hand? On a first run the chooser's **Recent** group offers **Create Example
Repository**, which builds one and opens it.

This walk-through reviews a local repository. A pull request is read with the same keys and opened a
different way — see <doc:OpeningAPullRequest>.

## Open the repository

1. The app opens on its welcome window. On a first run a hint sits beside **Open Repository…**,
   saying what to point the app at: a repository whose local changes are the review. Click
   **Open Repository…** on the left.
2. Pick the repository's **top-level folder** — the one the `.git` folder sits in — and click
   **Review**.

The review appears. Changed files on the left, the list starting at the top of the sidebar. The
first file's diff on the right, staged and unstaged changes together. A hint bar along the bottom, naming what the keys
do right now.

The keyboard is on the file list — file-mode. Everything from here is a keystroke.

## Walk the changed files

3. Press `j`. The selection steps down the file list, and the diff pane follows at once.
4. Press `k`. It steps back up.

## Move into the diff

5. Press `l`. The keyboard crosses to the diff pane — hunk-mode — and exactly one hunk is
   highlighted. The hint bar changes with it: `j` and `k` now walk hunks, not files.
6. Press `j` a few times. Past the file's last hunk the highlight rolls into the next file, and the
   file list follows.

## Mark a hunk viewed

7. Press `Space`. The hunk folds to its banner and its checkbox fills. Once every hunk of a file is
   marked, the file ticks itself off in the list and the count in the toolbar moves up.

   > Note: A viewed hunk is a staged hunk. `Space` stages exactly the region it marks in git's
   > index, and pressing it again unstages the same region — see <doc:MarksAndProgress>.

8. Press `Esc`. The keyboard is back on the file list.

## See every key

9. Press `?`. The shortcuts overlay lists the whole keymap, and the review behind it goes quiet
   until you close the overlay with `Esc`.

That is a review: pick a file, walk its hunks, mark what you have dealt with. What is marked is
staged, so a review that reaches the last hunk has assembled the commit on the way.

## Walked alongside, the first time

The walk-through starts on the welcome window, at **Open Repository…**. The first review then
opens on a welcome card, and after that a hint sits by the selected file
row, then by the highlighted hunk's banner, one at a time — each goes away the moment you make the
move it describes: pressing `l` takes the file-mode hint with it, marking a hunk takes the
hunk-mode one. The first pull request you open adds one more, on the toolbar's pull-request badge.
None of them comes back once it has gone. Settings ▸ General ▸ **Show the Tour Again** starts the
whole walk-through over.

## Where to go next

- <doc:TheThreeModes> — file-mode, hunk-mode, line-mode, and what each key means in them.
- <doc:MarkingWhatYouHaveRead> — what a mark does, and how a file completes itself.
- <doc:ReadingAroundAChange> — more context when a hunk is too small to judge.
- <doc:EditingWhileReviewing> — fix a line, or leave a review TODO where you found the problem.
- <doc:StagingLineByLine> — take one line of a hunk instead of all of it.
