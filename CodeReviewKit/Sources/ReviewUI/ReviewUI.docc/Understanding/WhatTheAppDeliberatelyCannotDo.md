# What the app deliberately cannot do

The absences that are decisions rather than gaps — and the two promises that are narrower than they
sound.

This is a single-user tool for walking an unfamiliar diff, judging it, and writing findings down
where the fix has to happen. Most of what it does not do, it does not do on purpose.

## Git stops at the index, plus one door out

No push, no branch, no checkout, no discarding changes. Other tools do that well, and a review
surface that also built history would be a different program.

Staging is the one carve-out below that, and only because that is what a mark *is*: the record of a
judgment, kept where git keeps everything else (<doc:MarksAndProgress>). There is no staging
porcelain around it — nothing that stages for its own sake. Approving a local review is the
one exception: it commits everything staged, which is what was marked viewed plus anything you staged elsewhere, because the reviewer of a local repository is
also its author, and a finished review has nowhere else to put the commit it already staged
(<doc:LocalRepositoriesAndPullRequests>). Nothing else on this page's list moves — still no push, no
branch, no checkout, no discard.

## The app does not review for you

It generates no findings and applies no fixes. It writes what you write — a review TODO in the file,
or a comment on a pull request — and what you accept of the proposals Claude Code hands it
(<doc:ReviewingWithClaudeCode>). What happens to those afterwards, and who works them off, is outside
the app by design.

## One diff, one layout

The unified diff is the only layout. There is no side-by-side split, and comparing two things means
two windows (<doc:WorkingInSeveralWindows>).

There is no search inside the diff. Motion is the file tree and the hunk walk — a file you want by
name you find with `/` in the tree (<doc:WalkingTheChangedFiles>), and the text of a change you
read.

## Single user

No team workflow, no assigning a review to anybody, no approval as policy. What you see of other
people is what a pull request already holds — their comment threads, and the reviews that have been
requested of you (<doc:ReopeningARecentReview>). Submitting a verdict sends *your* verdict, a comment
with it, and your pending comments, and that is the whole of what this app puts back. A comment thread's resolved
state is shown here and changed on github.com.

**Facts about the pull request, never about the people on it.** The info card says *Approved* or
*Changes requested* because that is a state of the pull request, in the same category as *has
conflicts* (<doc:ReadingThePullRequestInfo>). It never says who gave that verdict, who was asked
for one, or who is still to answer — no per-reviewer list and no requested reviewers. The one thing
it says about a person is what *you* did: the chooser marks a pull request you have not yet approved
or requested changes on, which is the same question `review-requested:@me` already asks on your
behalf.

## Five places the window does not behave like other Mac windows

The app wears the platform's design language, and departs from its habits in five places. Each is a
decision, and each is here rather than hidden:

- **The file list does not collapse.** Every key the review binds is aimed at one of the two panes,
  and a window with one of them gone is a window where half the keymap points at nothing. The toggle
  is removed from the toolbar, its two shortcuts do nothing, and dragging the divider to zero snaps
  the list straight back.
- **The pull request's facts open by mouse only.** The state badge in the toolbar is the one way in.
  A key for something read once per review is a key taken from the navigation loop
  (<doc:ReadingThePullRequestInfo>).
- **Space means *viewed*, not Quick Look.** In a review the most-pressed judgment deserves the
  biggest key (<doc:MarksAndProgress>).
- **The toolbar cannot be customised.** It carries three things — the badge, the title, the progress
  — and each of them is about the review in the window rather than about a task you might not want.
- **The badge's state is a colour and a label, not four glyphs.** Draft, open, merged and closed
  share one symbol and differ by tint; what a screen reader announces names the state in words, so
  the colour is never carrying it alone.

## macOS only

There is no iOS or iPadOS version and there will not be one. The app is a modal keyboard surface
that edits files in place, and neither half has a touch story worth having.

## What leaves the Mac

- A **local** review makes no network connection at all.
- `api.github.com` is the only host the app ever reaches, and it reaches it for two things: the pull
  request you opened, and — once a token is stored — the pull requests waiting on you, which the
  chooser asks for every time it appears (<doc:ReopeningARecentReview>).
- With **Let Claude Code propose comments** on, the app listens on `127.0.0.1`, port 17234, which only processes on this Mac can reach, and nothing a proposal says leaves the Mac until you accept it (<doc:ReviewingWithClaudeCode>).
- No telemetry, no analytics, no crash reporting to anyone.

Inside a repository the app reads and writes that repository's own files, and reaches only folders
you granted it through the open panel (<doc:OpeningALocalRepository>). The one thing it looks for outside
them is the GitHub CLI, to offer you the token it holds — and the sandbox is free to refuse even that
(<doc:SettingUpAGitHubToken>). Its own state is small and lives outside your repositories: the list
of recent reviews, the context width, the clipboard switch, the proposals on a pull request whose
review you have not submitted yet, and the token in the Keychain.

## No compiled command, no URL scheme

A sandboxed app is given permission to read a folder, not a string naming one, so the app installs
no command, declares no URL scheme, and offers no wait flag or exit codes to script against —
ADR-011. What reaches it instead is a Launch Services document open, which is not a
string: `open -b de.JulianKahnert.CodeReview <path>`, "Open With", and a Dock drag all carry the same
grant the open panel's own choice does — <doc:OpeningFromTheTerminal>. A launch can also name a pull
request outright, in the one form that needs nothing from disk (<doc:LaunchArguments>).

## A promise that is narrower than it sounds

**The review is keyboard-driven, but not everything is keyboard-reachable.** Every key that matters
to reading and judging a diff is on <doc:Keymap>, and no status is carried by colour alone — each
mark state is a different shape. Six things need the pointer:

- the divider between the panes (<doc:WalkingTheChangedFiles>),
- the three context buttons (<doc:ReadingAroundAChange>),
- the path in the diff band, which no key copies (<doc:OpeningWhatYouAreReading>),
- the pull request badge in the toolbar, which is the only way to open the card of facts and binds
  no key at all (<doc:ReadingThePullRequestInfo>),
- a commented line's own bubble, which opens *that* remark — where `c` opens the file's list at its
  first (<doc:CommentingOnAPullRequest>),
- a stretch of code to copy — a drag selects across the lines of a hunk, and ⌘C copies it
  (<doc:CopyingCode>).

VoiceOver over the diff surface is a stated non-goal. Rows and controls carry labels, but the diff
itself has not been designed to be read aloud.
