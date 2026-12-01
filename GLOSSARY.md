# Glossary

The app's words for the things it shows. Code, tests, issues and the manual use these terms and
avoid the ones listed against them.

**Chooser**
The screen a window opens on, listing what can be reviewed: the identity column on the left, the
groups on the right.
_Avoid_: dashboard, welcome screen

**Your Turn**
The chooser group of pull requests whose next move is the reviewer's: their own pull requests that
need them, then the review requests they have not answered.

**Waiting**
The chooser group of the reviewer's own open pull requests whose next move is someone else's.

**Recent**
The chooser group of reviews the reviewer opened before — local repositories and pull requests —
newest first.

**Local repository**
A git repository on this Mac, reviewed as its uncommitted changes; *Local* for short, as the
chooser's legend names its bar. The other kind of review is a pull request. Git's own term stays
where git's own concept is meant — the index against the files on disk — and in the code below the
adapter seam (`ReviewRef.workingTree`, `WorkingTreeRepository`).
_Avoid_: working tree, local tree, working copy

**Placeholder**
The one dimmed line an answered chooser group with no rows holds in its card, under its header. A
group with no answer — no token, a refusal — has no placeholder; it is not there.
_Avoid_: empty state (that is the whole chooser's, and it has none)

**Own pull request**
An open pull request the reviewer wrote. It sits in *Your Turn* or *Waiting*, never in both.
_Avoid_: my PR, authored pull request

**Review request**
An open pull request on which GitHub lists the reviewer as a requested reviewer.

**Human review**
The strongest latest review a person left on a pull request: changes requested, then approved, then
commented. A bot's review never counts as one, nor one its own author left.

**Owner**
The GitHub account a repository belongs to — the first part of `owner/repo`. A local
repository's owner is the one its `origin` remote names on GitHub; a local repository without such
a remote has none.
Whether the account is a person's or a team's makes no difference, and the app names neither.
