# Stage line by line

Taking one changed line of a hunk into the commit instead of all of it.

Line-mode is one step further in than the hunk. It is `git add -p`'s `e` without the patch editor:
part of a change, even part of one unbroken block, can go into the commit on its own.

## Steps

1. Highlight the hunk in hunk-mode, then press `l` or `→`. A cursor appears on the first changed
   line you can already see, not the hunk's first — scrolled halfway down a big hunk, that is the
   line under your eyes, and the pane does not jump back up to show you one
   (<doc:ReadingAroundAChange>).
2. Press `j` or `↓` and `k` or `↑` to walk the changed lines. Context lines are skipped — every
   stop has to be one `Space` can act on.
3. Press `Space` to stage the line under the cursor, or to unstage it again.
4. Press `Esc`, `h` or `←` to go back to the hunks.

## What you see while you do it

- A line the index already holds steps back and reads dimmed, so what is left to take is what
  stands out.
- The hunk's checkbox switches to its in-progress state, and so does the file's row in the tree.
  One staged line is enough to stop a file reading as untouched. The states are listed in
  <doc:MarksAndProgress>.
- The pane holds still. Walking the cursor scrolls nothing while the next line is already on
  screen; only reaching the top or bottom edge moves the diff, and then only far enough to show
  that line. This is deliberately not the hunk step's behaviour, which puts every hunk at the top
  edge (<doc:WalkingHunks>).

`i` and `t` work here too, and open at the line under the cursor — <doc:EditingWhileReviewing>.

## A brand-new file, and a deleted one

Both work the same way, one line at a time. There is no other side to compare against, so the whole
display *is* the change and every line of it is a stop for the cursor.

- **A new file:** take the lines you mean to commit and leave the rest out of it.
- **A deleted file:** take the deletion apart line by line. Staging the last line records a removal
  of the file, not a file emptied to nothing.

One shape does not split: a symlink or a submodule pointer that was added or removed whole. It has
no lines to address, so `Space` records the whole entry instead of refusing. A symlink or submodule
pointer that *changed* refuses — <doc:MarksAndProgress>.

A **residue** row — content staged and then reverted on disk — never opens a cursor at all: `l`
does nothing on it, because there is no content on disk for a cursor to stand on.

## On a pull request

The layer opens and the keys work the same. What they write is different, because there is no index
here — only GitHub's per-file **Viewed** state.

- Marking a line reaches GitHub as nothing, unless it is the last change line of the file left to
  credit. GitHub keeps one checkbox per file and nothing finer, and a file is ticked only once all
  of it has been marked.
- The line stays marked on your screen all the same, including through the read that follows the
  press: line-by-line credit is kept for this session, because the host has nowhere to put it.
  Quitting is what forgets it.
- Taking a line back is not symmetrical: on a file GitHub holds as viewed, it un-ticks the file at
  once. What you had credited around it stays credited here.

Coverage is never rounded up, always rounded down — <doc:WhyFilesCompleteThemselves>.
