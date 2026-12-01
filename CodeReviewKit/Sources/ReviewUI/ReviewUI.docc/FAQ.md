# Questions and answers

Short answers to the things that surprise people, each one pointing at the page that explains it.

Nothing is only here. Every answer is a sentence or two and a link to where the fact lives.

## Opening a review

### Where do I download it?

From the Mac App Store, at
[apps.apple.com/app/id6799900907](https://apps.apple.com/app/id6799900907); it needs macOS 26. See
<doc:Installing> for what the app needs.

### Why doesn't it reopen my last review any more?

Because it never resumes one by itself. The app opens on its chooser and waits for you to pick, so
nothing is read until you say which review. See <doc:ReopeningARecentReview>.

### Why did a recent review disappear from the list?

Its folder is gone. A local row whose folder no longer exists is dropped before the chooser
is shown, silently. A row on a volume that is not mounted is left alone and comes back with the
drive. See <doc:ReopeningARecentReview>.

### Why does it ask for a second folder?

Because what the review has to read lies outside the folder you chose — you picked a folder inside a
repository, or a linked worktree whose git data lives elsewhere. Both grants are remembered
together, and a folder already granted is never asked for again — including the repository behind a
second worktree of it. See <doc:OpeningALocalRepository>.

### How do I open a review with `codereview .`?

Paste the one line CodeReview ▸ **Copy Terminal Command…** copies for you into `~/.zshrc`. Nothing
is installed — a sandboxed app cannot write outside its own container — so the alias is the whole of
setup. See <doc:OpeningFromTheTerminal>.

## Reading the diff

### Why is only some code coloured?

Colour comes from the file's name, and only Swift, JSON, YAML and shell files have a lexer.
Everything else renders as plain text, Markdown included, on purpose. See <doc:LanguageSupport>.

### Why does scrolling run past the hunk I am on?

The half-page scroll is bounded by the pane, not by the hunk, so at the end of a tall hunk it
carries on into the next one. The highlight stays where it was. See <doc:ReadingAroundAChange>.

### Why is there no side-by-side view?

The unified diff is the only layout. Comparing two things means two windows. See
<doc:WhatTheAppDeliberatelyCannotDo>.

## Marks and progress

### Why did my checkbox clear after I edited the file?

Because the mark recorded a region of text, and that text is now different. Only the hunk you
changed resets; its neighbours keep their marks. See <doc:HowMarksSurviveAnEdit>.

### Why is something already ticked when I open a review?

Because it is already staged. A mark *is* a staged region in git's index, so `git add` in a terminal
reads here as a mark, and a mark made here shows up in `git status`. See
<doc:HowMarksSurviveAnEdit>.

### Why can't I tick this file off?

Some paths refuse a mark rather than staging something else: content behind a git filter, and a file
with unresolved conflicts. A changed symlink or submodule pointer refuses a hunk and a line but
takes a whole-file mark. The checkbox holds and a banner gives the reason. See
<doc:MarksAndProgress>.

### Why didn't the count move when I marked a hunk?

The count is files viewed over files changed, and a file counts only once every one of its hunks is
marked. See <doc:MarksAndProgress>.

## Pull requests

### Do I need a token to review my own code?

Not for a local repository: that review needs no token, no account and no network. A token is only for
reading and writing a pull request. See <doc:SettingUpAGitHubToken>.

### Why does a suggestion on a pull request not clear the checkbox?

Writing is not marking. A suggestion is a comment on your pending review; the checkbox is GitHub's
per-file **Viewed** state, and `Space` is the only thing that writes it. See
<doc:CommentingOnAPullRequest>.

### Where did my comment go? It is not on GitHub.

Nothing is published until you submit the review with ⌘⏎. Until then it sits on your pending review,
which is GitHub's own state, so quitting the app does not lose it. See
<doc:CommentingOnAPullRequest>.

### Why does the hint bar say *edit* when `i` writes a comment?

The bar's word for `i` is the local repository's, and it is not swapped per kind of review. Over a pull
request `i` opens a comment composer and changes no file. See <doc:CommentingOnAPullRequest>.

### Why can I see that a thread is resolved but not resolve it?

Resolution is shown here and changed on github.com. The review reports what the host holds rather
than writing it. See <doc:CommentingOnAPullRequest>.

### My token stopped working. How do I replace it?

The review asks by itself: a pull request the host refuses raises the prompt again, once, over the
review that could not be read. Or ask for it yourself — Settings ▸ **GitHub Token** takes a new one
whenever you want, and saving there opens nothing. The chooser also offers a tip when no token is
stored or the host refused the one that is. An environment variable still wins over what you save.
See <doc:SettingUpAGitHubToken>.

## Keys and windows

### Why did my keys stop working — and why do they now come back?

Something else took the keyboard: another window, a panel, or a click on a control. The review
claims it straight back once its window is the one you are talking to. Only an open editor and an
open comment composer outrank that claim. See <doc:WorkingInSeveralWindows>.

### Why can't I resize the panes from the keyboard?

The divider has no key. It, the three context buttons, the path in the diff band, the toolbar's pull
request badge, a commented line's own bubble and selecting code to copy are the six places the
pointer is needed. See <doc:WhatTheAppDeliberatelyCannotDo>.

### Why does the file list come back when I drag the divider shut?

Because there is no layout without it. Every key the review binds is aimed at one of the two panes,
so the file list cannot be collapsed — by the divider, by a toolbar button, or by the shortcuts
other apps use for it. See <doc:WhatTheAppDeliberatelyCannotDo>.

### I pressed `Esc` and what I had typed was gone.

`Esc` is the cancel key in an editor and in a comment composer, so it throws the typing away — at
once, and with nothing to confirm. ⌘⏎ is the one that keeps it, on both. See
<doc:EditingWhileReviewing>.

### Why did ⌘Z do nothing?

Which ⌘Z you get depends on whether something is being typed. Once an edit is committed there is one
level to take back and no redo after it. Typing thrown away with `Esc` was never written, so there
is nothing there to take back. See <doc:MenuBar>.
