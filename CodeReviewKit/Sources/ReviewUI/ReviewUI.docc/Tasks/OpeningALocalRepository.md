# Open a local repository

Pointing the app at a repository on this Mac and reading its uncommitted changes.

## Steps

1. Press ⌘O, or click **Open Repository…** in the chooser. The menu item is File ▸ Open Repository….
2. In the panel, choose the repository's **top-level folder**. The panel takes folders only.
3. Click **Review**.

A terminal is the other way in — no panel, no click: <doc:OpeningFromTheTerminal>.

The review replaces whatever that window held. Press ⌘N first to keep the review you already have —
see <doc:WorkingInSeveralWindows>. The repository also joins the chooser's list, so getting back to
it later is one click: <doc:ReopeningARecentReview>.

## Trying the example repository

With **Recent** empty — a first run, or every row swept away — the chooser offers a second way in:
a tip under the **Recent** heading, with **Create Example Repository**. It builds a small Swift
repository with one commit, then uncommitted edits, moves, a deletion and new files spread over
subfolders, and opens it at once, the same way any other repository would.

Every click rebuilds it from scratch, so a mark left from an earlier look is gone the next time.
Closing the tip is an answer, and it stays closed — the same rule the token tip follows. While
**Recent** holds a row, the tip is not shown.

This is a local repository only: reviewing a pull request needs a network and a token, which is
exactly what a first run does not have, so there is no example pull request.

## What opens

- **Left — the changed files.** Every changed file as a nested folder tree, indented rather than listed
  as full paths. A folder chain with nothing else in it renders on one row. Click a file row to
  select it: the diff follows and the keyboard moves to the file list with it. Folder rows are not
  clickable, and neither are hunks.
- **Right — the diff.** The selected file against `HEAD`, staged and unstaged changes together, as a
  unified diff.
- **Bottom — the hint bar,** naming what the keys do in the pane the keyboard is in.

The first file is selected and the keyboard is on the file list. From here on:
<doc:WalkingTheChangedFiles>.

## Which files it leaves out

A new file that the repository's own ignore rules match is not listed: its `.gitignore` files, at
any depth, and `.git/info/exclude`. A file git already tracks is always listed once it changes,
whatever those rules say.

Your global ignore file — `~/.config/git/ignore`, or whichever file `core.excludesFile` names — is
read only once you grant it. Until then, a file only that file ignores, such as `.DS_Store`, is
listed as a new file. To grant it:

1. Open Settings with ⌘, and choose **Git**.
2. Under **Ignore**, click **Choose Ignore File…** and choose the file.

From the next read on, what it ignores is left out. **Forget** brings those files back.

## When it asks for one more folder

The panel grants the folder you chose and everything inside it. Two shapes need a second grant,
because what the review has to read lies outside that folder:

| What you chose | What it asks for |
|---|---|
| A folder **inside** a repository | the repository's top-level folder |
| A **linked worktree** or a **submodule** | the repository its git data lives in |

A card headed **One more folder** says which case this is before any panel opens. **Choose
Repository…** runs the panel, already pointed at the folder the app found. **Cancel** declines, and
nothing opens.

For a worktree the review still opens on the folder you chose — its files are its own, and the
second grant only reaches the history behind them. Both grants are remembered together, so that
folder is asked about once and never again — however you open it next: from the chooser, with ⌘O,
or with `codereview .`. Another worktree of a repository already granted asks nothing at all. Why
the app remembers a grant and not a path: ADR-011.

## When nothing comes up

| On screen | What it means |
|---|---|
| **Nothing to review** — "The local repository matches HEAD." | The repository opened and has no uncommitted changes. |
| **Could not read the changes** — "‘…’ is not a git repository." | The folder is not a repository, or its top level was never granted. |

The review is live from then on: an edit made anywhere re-reads it, and a read that fails is
reported beside the changes rather than instead of them. See <doc:KeepingTheReviewUpToDate>.

## On a pull request

None of this applies. A pull request is not on this Mac, so there is no folder to choose and no
grant to give — it is opened by address instead. See <doc:OpeningAPullRequest>.

Ignore rules do not reach it either: a pull request lists every file it changes, with or without a
granted global ignore file.
