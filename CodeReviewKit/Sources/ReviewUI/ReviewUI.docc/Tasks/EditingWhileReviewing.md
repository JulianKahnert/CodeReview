# Edit while reviewing

Fixing a line, or leaving a note where the fix has to happen, without leaving the review.

Noticing something and writing it down should not mean abandoning the review, opening an editor and
hunting for the line again. `i` and `t` both open the file in a card over the review, scrolled to
the hunk in front of you; from a file row it opens at the top of the file.

## Fix a line

1. Press `i` on the highlighted hunk. The card opens holding the whole file, scrolled to that
   change with the caret on it — scrolled partway into a big hunk, that is not the hunk's first
   change, and the pane does not jump to show you the one it isn't (<doc:ReadingAroundAChange>).
2. Type. While the editor is open the review keys do nothing — every keystroke lands in the text,
   and what lands is what you typed: macOS's quote, dash and text substitutions are off here
   whatever System Settings says, because a curly quote in source is source that does not compile.
3. Press ⌘⏎. The edit is written to the file, the review re-reads, and the keyboard is back on
   the diff.

`Esc` leaves without writing anything: it throws the typing away at once, with no confirmation and
no second press. The two keys are the only ones that end a session, and they are the same pair in a
pull request's comment composer (<doc:CommentingOnAPullRequest>).

A click outside the card discards it, exactly as `Esc` does. An editor you leave untouched writes
nothing either way.

## Leave a note in the file

1. Press `t` instead of `i`. The same editor opens, with a marker line already inserted above the
   change and the caret at the end of it.
2. Type the instruction and press ⌘⏎.

The marker is `// TODO(review): `, indented like the change it sits above, and its comment token
follows the file's language: `#` in YAML and shell files — `.yml`, `.sh`, a `.zshrc` — and `//`
everywhere else, JSON and a file with no extension included. It is deliberately distinct from an
ordinary TODO, so a review's own notes are findable afterwards.

A marker with nothing typed after it is not written. Leaving one empty costs nothing.

## From line-mode

`i` and `t` work there too, and open at the line under the cursor: `i` puts the caret on it, `t`
puts the marker directly above it. Leaving the editor puts you back on that line rather than out on
the hunk (<doc:StagingLineByLine>).

Opening the editor does not scroll the pane behind it either: what you were reading is where the
card puts you back when you leave.

The editor itself is the same either way — it always holds the whole file, and the line only
decides where it opens.

## From a file row

Some remarks are about the file rather than about a change in it — it does two jobs, it is in the
wrong place, it should not be in this commit at all. `i` and `t` say that from file-mode:

1. Press `t` on the file row. The card opens holding the whole file, with the marker line already
   inserted above the first and the caret after it. `i` opens the same file with the caret before
   its very first character — nothing is inserted for you, so a line of your own needs its own
   line break.
2. Type and press ⌘⏎. What you typed lands at the top of the file; nothing else in it is touched.

The marker carries no indentation here — there is no line above it to copy any from — and the
comment token still follows the file's language. Leaving the editor puts you on the **diff** rather
than back on the file row, because your note is now a change of its own and that is where you can
read it.

An editor you leave untouched writes nothing, and `Esc` throws the typing away, exactly as in a
hunk. It verifies the file like every other edit, so it can be refused when something else wrote
the file first.

Three kinds of file have nothing for it to land in, and the press says so on the banner instead of
doing nothing:

- a file git shows as **deleted** — putting a line in it would re-create it;
- a **binary** file, or one on a pull request whose diff the host withheld;
- a file that is entirely **residue** — content staged and then reverted on disk
  (<doc:MarksAndProgress>).

## Undo, and a refused edit

⌘Z undoes the last edit. Exactly one level is kept: the next edit replaces it. It is the safety net
for a *written* edit — typing thrown away with `Esc` was never written, so there is nothing to take
back.

If the write is refused — the file moved under you, or its text cannot be written back — the editor
still closes, nothing on disk changes, and a banner reads **The edit was not applied** with the
reason beside it. Your text is not lost: **Copy** on the banner puts it on the pasteboard.

## A residue row

Neither key opens on a **residue** row — content staged and then reverted on disk. There is
nothing on disk for an edit to land in, so `i` and `t` do nothing there; `Space`
stages the revert instead (<doc:MarksAndProgress>).

## On a pull request

Neither key edits anything. The files are the author's and they are on GitHub, not on this Mac, so
`i` and `t` open a **comment** instead: `i` carries the hunk's lines as a suggestion, `t` opens the
composer for prose alone. No marker line is written and no comment token is involved — see
<doc:CommentingOnAPullRequest>. In hunk-mode the new thread anchors at the same line the working
tree's editor would open at — the change you can already see, not always the hunk's first.

From a **file row** both keys open a comment about the whole file, which is the same intent as the
note at the top of the file and a different mechanism: nothing is written into anybody's file, and
the remark goes onto your pending review anchored to the file rather than to a line. Nothing there
is refused — not a deleted file, not a binary one, not one whose diff GitHub withheld — because a
comment about a file needs no diff to hang on.
