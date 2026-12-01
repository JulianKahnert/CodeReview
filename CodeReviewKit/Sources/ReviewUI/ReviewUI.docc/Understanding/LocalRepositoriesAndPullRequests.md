# Local repositories and pull requests

What the two kinds of review share, where they part company, and what a host is allowed to withhold.

Two things can be reviewed here: the uncommitted changes in a repository on this Mac, and a GitHub
pull request. They are one surface because the surface knows nothing about where the changes come
from — it renders what it is handed, and the two sources answer the same questions. That is what
makes a pull request a second source rather than a second app (ADR-005).

## What is the same

Everything about the diff, because the diff is the diff: the file tree, the hunks and their banners,
the three modes and the motion between them, folding, the context width, syntax colour, and the
gesture that marks something as dealt with.

## Where they differ

| | A local repository | A pull request |
|---|---|---|
| Under review | uncommitted changes against the last commit | the pull request's files, read live from GitHub |
| What it needs | a folder you granted through the open panel | a token, and the network |
| A mark writes | a staged region in git's index | GitHub's per-file **Viewed** checkbox |
| `i` and `t` | write to the file | write a comment on the pull request |
| The path in the diff band | copies it | copies it |
| `o` | opens the file in Xcode, at the line you are reading | opens the pull request on github.com, at this file |
| `c` and `r` | not bound at all | the comments, and the incremental range |
| ⌘⏎ | keeps what you are typing, or opens the verdict — approving commits what is marked viewed, with the commit message you type on the card | keeps what you are typing, or submits the review — with the comment you type on the card |
| Staying current | driven by the file system | driven by a poll of the host |
| Residue rows | content staged and reverted on disk renders as its own row, which `Space` resolves | never happens — a pull request has no index to leave anything staged in |

Nothing is missing from either column by accident. Where a source cannot honour something, the
affordance does less rather than breaking: the path still copies on a pull request, and `i` still
opens a place to write.

## What each side cannot have

A pull request's files are the author's and are not on this Mac, so there is nothing here to edit
and nothing to hand to an editor. That is why `o` opens the pull request itself rather than a file
on this machine, and why `i` and `t` reach a comment instead (<doc:EditingWhileReviewing>,
<doc:OpeningWhatYouAreReading>).

A local repository has nowhere to keep a comment. There is no thread to read, nobody to address, and no
pending review to attach one to, so the whole comment surface is absent and its keys are unbound
(<doc:Keymap>).

The two are never mixed. A local repository does not know which pull request it will become, and a pull
request does not know whether you have it checked out somewhere; each review is addressed on its own
and shows only what its own source says.

## What a host can withhold

A local repository is read whole. There is no answer to doubt, so a local review never has to admit
anything about itself.

A host's answer is not like that. GitHub caps a file list, omits the patch for a file it will not
send text for, and can lose the commit a comparison was measured from. The review says so in a
banner above the panes, rather than showing less and looking complete:

| The banner | What happened |
|---|---|
| **Showing 300 of 742 changed files** — *GitHub withheld the rest of the list.* | The host caps a comparison at 300 files, and a pull request's file list at 3,000. |
| **Showing the whole pull request** — *The commit your last review was left at is gone.* | It was force-pushed away, so there is nothing to measure "since then" from. |
| **Showing the whole pull request** — *You have not reviewed it yet, so there is no baseline to measure from.* | Nothing has been reviewed yet, so the same fallback applies. |
| **Showing the changes without their comments** — *GitHub did not answer with the comment threads.* | The files arrived and the threads did not. Silence would look like a pull request nobody has commented on. |

There is one banner slot, so when two of those are true at once it shows the one that withholds the
most. A truncated file list wins over everything, because only a withheld *file* can let you sign
off on something you were never shown. Missing comments come next, ahead of the two that announce
showing the whole pull request — those two say there is *more* on screen than you asked for, not
less.

Losing the comments never empties them. A read that did not answer with the threads leaves what you
already had: the speech bubbles, their counts and an open comments popover all stay as the last
answer that worked left them, and the banner is the only thing that changes. That is deliberate —
"we could not read them" and "there are none" are different sentences, and the review keeps them
apart even when the banner is busy saying something else.

A file whose text the host did not send is still a row in the tree. Its pane reads **No text diff
from GitHub** and it is marked as one unit, rather than quietly reading as an empty file.

The speech bubbles beside those rows are the pull request's comment threads, counted per file —
<doc:CommentingOnAPullRequest>.

Two of those banners are the incremental range answering honestly. Asking for "only what is new"
asks the host a different question rather than hiding rows on screen, so where it cannot be
answered the review falls back to the whole pull request and the banner names which of the two
reasons applies (<doc:CommentingOnAPullRequest>).

Underneath all four is one promise: **a review never silently omits a change.** What the answer has
to admit about itself reaches the reviewer, because a review that showed part of a change set
without saying so would let somebody sign off on changes they were never shown.
