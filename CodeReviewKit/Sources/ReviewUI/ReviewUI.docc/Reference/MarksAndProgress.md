# Marks and progress

The checkbox states, what a mark writes in each kind of review, and which paths refuse one.

## The checkbox

| It shows | The app calls it | It means |
|---|---|---|
| No box at all | not viewed | untouched — none of it is recorded |
| A hollow checked box, orange | partially viewed | in progress — part of it is recorded |
| A filled box, green | viewed | all of it is recorded |
| A small spinner | marking | the mark has gone out and has not been answered yet |

The checkboxes differ in shape and not only in colour, and they are the same size, so a row
never shifts as it fills.

- **A file row** carries one once the file has a mark. A viewed file's row dims.
- **A hunk banner** carries one once the hunk has a mark.
- **A seam inside a split hunk** carries one for that piece alone, once it has one.

While the spinner is up the row claims neither value, because neither is true yet. A hunk still
folds on the press — only the claim waits. Over a local repository the answer is usually too fast to
see; over a pull request it is a round trip to GitHub.

**The spinner belongs to the row you pressed on.** Mark a hunk and the hunk's box spins; the file's
row in the tree keeps the box it already had until the answer lands, so ticking off the second of
three hunks leaves it standing. It is a file's *own* mark — `Space` on a file row — that spins there.

## Progress

The window's toolbar counts the review, at its trailing end: `7/12 viewed` beside a bar — **files viewed
over files changed**. It is about the review rather than about the list, which is why it sits with
the window's title rather than over the file names. A file counts only once it is whole. Marks that address less than a file — a hunk, a run,
a line — move nothing in that count until the last of them lands.

## What a mark writes

| | A local repository | A pull request |
|---|---|---|
| A mark is | the region staged in git's own index | GitHub's per-file **Viewed** checkbox |
| The finest thing recorded | one changed line | one file on GitHub, one changed line in the session |
| Partial credit lives | in the index, as staged content | in this session only, above GitHub's per-file state |
| It survives quitting | yes — it was never the app's to keep | files yes, anything below a file no |
| Something else can change it | `git add` in a terminal, or any other tool | the checkbox in the browser, whose word wins |

Changes that are already staged when a review opens are already marked — and a mark clears itself
again as soon as its content changes, because the file on disk stops matching what the index holds
there. Neither is replayed by the app, and there is no separate store to fall out of step:
<doc:HowMarksSurviveAnEdit>.

**A file with no diff to show is still a file to mark.** A binary file is listed like any other, and
its pane reads *Binary file not shown* rather than trying to render bytes as text. So is a rename
that changed nothing, and — on a pull request — a file the host sent no patch text for, which reads
*No text diff from GitHub*. None of them has a region to address, so `Space` records the whole file;
there is nothing finer to record.

Why credit never rounds up from a line to a file: <doc:WhyFilesCompleteThemselves>.

## A hunk the index holds part of

Stage part of a hunk — here, or with `git add -p` in a terminal — and the hunk stops being one
thing:

- It renders as its **change runs**: the unbroken stretches of added and removed lines that its
  unchanged lines cut it into. The hunk's banner opens the first run, a light seam opens each run
  after it, and every one of them carries its own checkbox.
- `Space` on a run addresses that run alone, and the highlight moves run by run.
- Lines the index already holds read dimmed, so what is left to take is what stands out.
- Each box answers for its own run: the banner's for the first one, each seam's for the run below
  it. So a first run taken whole leaves the banner filled while a seam under it still reads in
  progress. A run holding part of its lines shows the in-progress box, and so does the file's row in
  the tree — one staged line is enough.
- `Space` on an in-progress atom **completes** it. It never clears it.

**Residue is not hidden.** Staged content a hunk holds but cannot account for — wherever inside it
it sits — makes the whole hunk read in progress rather than complete. A mark on that hunk would
flush the residue away, so it is refused instead; see *What a mark writes to your repository*.

Content that is staged and then reverted on disk gets its own row rather than being folded
silently into the hunk it sits beside. It renders as a banner over removal-only lines, sorted in
among the file's ordinary hunks by where it sits — **Staged, not on disk** in place of a checkbox; `Space` on
it stages the revert. A whole file can be nothing but this: staged, then reverted entirely, or staged
as a brand-new file and deleted again before the review opened. Either way the file is listed, unviewed, and its content is on screen — never an empty pane hiding
what a commit would resurrect.

## What a mark writes to your repository

These are the writes the app makes, and what each one can and cannot undo.

- **Working-tree marks stage in git's index.** `Space` writes the region into the index and nothing
  else — no file on disk changes. **Staged-only content** — content where the index differs from both
  `HEAD` and the file on disk — exists nowhere but the index, so a mark or unmark that would
  overwrite it is refused, for a hunk, a run, a line and a whole file alike. The banner names the
  file. `Space` on the **Staged, not on disk** row is the one gesture that discards such content on
  purpose; so is `git reset` in a terminal.
- **Approve on a working tree commits the whole index.** Not only what you marked in this session:
  everything staged, whatever put it there. The commit is made in-process with the repository's own
  `user.name`/`user.email`, else the identity from Settings, so it runs **no git hooks** and is **not signed**, even where your configuration asks
  for it.
- **Pull-request comments go into a pending review.** They stay on GitHub, not in the app, and only
  GitHub can delete them: the app does not discard a pending review, and quitting leaves it there.
- **`Space` in a pull request marks, and GitHub's Viewed checkbox follows the file.** Marks finer than
  a file stay in the app for the session; the file's Viewed checkbox flips on GitHub, visible to you
  on the pull request in the browser, once its last change is marked.

## What refuses a mark

Not every path can be checked off. The ones that cannot say so instead of staging something else:
the checkbox holds and a banner gives the reason (<doc:MarkingWhatYouHaveRead>).

| Path | What happens |
|---|---|
| Content that git hands to a filter — `filter=lfs` in `.gitattributes`, and every driver like it | refused in both directions: it can neither be ticked nor un-ticked |
| A **changed** symlink, or a **changed** submodule pointer | refused on a hunk and on a line; `Space` in file-mode still records the whole entry |
| A file with unresolved merge conflicts | refused, and it reads untouched |
| A hunk, run or line that has moved since you pressed | refused rather than writing a stranger's region |
| A mark or unmark that would overwrite staged-only content | refused, and the index is left as it was |

The app cannot run a content filter, so staging such a path would put the file's own bytes where its
pointer belongs and the next commit would carry the payload — ADR-007.

**Reading is untouched throughout.** Every one of these renders in the review exactly as anything
else does; only the checkbox is unavailable.

A brand-new file and a deleted one are not on that list, and neither is a symlink or submodule
pointer that was added or removed whole — see <doc:StagingLineByLine>.

That list is a local repository's. On a pull request there is no index to refuse anything, and a mark
fails only where the host says no — in the same banner, carrying GitHub's own sentence.
