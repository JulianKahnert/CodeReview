# Launch arguments

What a launch can name instead of the chooser, and which of the forms the sandbox refuses.

The app opens on its chooser. One thing can be named at launch instead: a pull request. Only the
first window honours it — a second window opens on the chooser as usual.

## The forms

| Argument | What it names | In the app |
|---|---|---|
| `--pr <url>` | the pull request at that web address | **works** |
| `--pr <number>` | that number in the repository the launch stood in | fails |
| `--pr` alone | the open pull request of the branch that repository is on | fails |
| `--repo owner/name` | the repository a number resolves against, instead of `origin` | **works** with a number; does not rescue the bare form |
| `--directory <path>` | where the launcher stood | names a folder; grants nothing |

A value beginning with `-` is read as the next argument rather than as a value, so `--pr --directory
…` is the bare form and not a pull request called `--directory`.

## Why a folder is what defeats a form

The number and the bare form are git questions before they are pull requests. The number reads the
repository's `origin`; the bare form reads its current branch as well.

The app is sandboxed. A folder reaches it only as a grant you give it through the open panel
(<doc:OpeningALocalRepository>), and a path typed on a command line carries no such grant. So a form
that has to read a repository ends up at a folder the app is not allowed to open, and fails.
`--directory` does not change that: it says where to look, because an app launched this way starts
in `/` rather than where the launcher stood — but saying where is not being allowed in.

The forms that work are the ones that need nothing from disk. `--pr <url>` is one. `--pr 41 --repo
owner/name` is the other: naming the repository outright replaces the `origin` lookup, so nothing is
read from a folder. `--repo` cannot rescue the bare form, which still has to ask a repository which
branch it is on.

A pull request opened this way still needs a token. With none stored, the prompt comes first and the
review opens as soon as it is saved — see <doc:SettingUpAGitHubToken>.

## When the launch names nothing usable

| What you see | When |
|---|---|
| The chooser, with a warning line under the list | the value is not a pull request address, there is no `origin` or branch to resolve it against, there is no token for the lookup, or the folder cannot be read |
| The chooser, as on any other launch | the branch has no open pull request, or no `--pr` was given |

A review that could only fail is never opened: a `--pr` that does not resolve is refused at the
door, and the reason is the sentence under the chooser's list.

A *local repository* is not named by an argument — that would be the text a folder's grant cannot arrive
as (ADR-011) — but a Launch Services document open reaches it the same way the open
panel does: <doc:OpeningFromTheTerminal>. There is still no URL scheme — see
<doc:WhatTheAppDeliberatelyCannotDo>.
