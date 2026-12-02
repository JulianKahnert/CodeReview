# CodeReview

A macOS app for **code review**: reading a diff fast, without touching the mouse.

It looks like a GitHub pull request. It's operated like lazygit. And unlike either of them, the
diff is **editable** — you can fix a line or drop a `TODO` right where you found the problem.

## Why

Most code under review today wasn't typed by the person reviewing it. That changes what a review
tool needs to be good at, and the existing options are each missing a different half:

- **GitHub's web PR view** has the right visual language — unified diff, red/green, per-file
  "Viewed" checkboxes — but effectively no keyboard navigation, and nothing you write is a change
  to the code, only a comment about it.
- **Local review of uncommitted changes** has no surface at all. The findings end up in a terminal
  while the code lives in files, so writing down a fix means leaving the review, opening an editor,
  and finding the line a second time.
- **Git GUIs** (Fork, Tower) give per-hunk granularity but no keyboard-first operation.
- **lazygit** gets the interaction model exactly right, but it's a git client, not a review tool.

This app takes GitHub's look and lazygit's keyboard model, and lets you edit the file under review
in place, as part of the review.

## Features

### Opens on a chooser

Every launch but a `--pr` one lands on the reviews it was pointed at most recently, newest first, and
opens none of them until one is picked. With a token it lists the pull requests waiting on you above
them.

- **⌘O** opens a local repository, **⇧⌘O** a GitHub pull request by URL or `owner/repo#123`.
- A row whose folder is gone is dropped silently, a moment after the chooser appears; a row that will
  not open lands back on the chooser carrying the reason. Nothing opens by itself, so nothing can open
  onto an error nobody asked for.

There is deliberately no terminal launcher: the app runs in the App Sandbox, where a grant cannot
arrive as text in `argv` — it comes from the reviewer, through the panel (ADR-011).

### What it reviews

A local repository against `HEAD`, staged and unstaged changes together — the "what just landed"
view — and a GitHub pull request, behind the same surface. Reviewing a *whole branch* is neither,
and stays out for a reason the marks make plain below.

### Review a local diff

- Left pane: every changed file, as a nested and indented folder tree like lazygit's — not a flat
  list of full paths. Right pane: the selected file's diff, with exactly **one hunk highlighted**
  at all times.
- Red/green change colouring in GitHub's visual idiom — one deliberate departure from it:
  Swift, JSON, YAML and shell source is token-coloured, everything else still renders plain.
- A changed line marks **what changed inside it**, the way GitHub's word diff does: the removal and
  the addition are compared with each other and the differing parts get a stronger fill. A change of
  indentation, a tab that became spaces, a space added at the end of a line — all visible, where
  before they were two rows that read identically.

### Keyboard-only operation

Everything is single-letter and modal. Three things still need the pointer: the divider between the
panes, the three context buttons, and the path in the diff band — clicking it is the only way to
copy the path, and the only way to open the file in Xcode.

| Where | Key | Does |
|-------|-----|------|
| File list | `j` / `k` | Previous / next changed file — the diff follows immediately |
| File list | `Space` | Mark the whole file |
| File list | `Enter` / `l` | Move focus into the diff |
| Diff | `j` / `k` | Previous / next **hunk** — not line |
| Diff | `Space` | Mark the highlighted hunk (stays put, so you can look again) |
| Diff | `l` | Into the hunk's lines: `j`/`k` moves, `Space` stages the line under the cursor |
| Diff | `i` | Edit the file, right here |
| Diff | `Esc` / `h` | Focus back to the file list |
| Editing | `Esc` | Back to normal mode, still in the diff |
| Anywhere | `?` | Full keybinding reference |

`j` past a file's last hunk **rolls into the next file**, so a whole review is one continuous
stream from the first hunk to the last. The file list becomes an overview and a jump target rather
than a step you have to walk.

A **context-sensitive hint bar** along the bottom always shows what the keys do in the pane you're
currently in — the app is meant to be learnable without reading anything.

### Mark what you've settled

- Mark individual **hunks**, not just whole files — GitHub only offers per-file. And where the
  index already holds only part of a hunk — `git add -p`'s `s` in a terminal, or lines staged
  here — the hunk shows the seam: it renders as its pieces, each with its own checkbox, and
  each marks (and stages) on its own.
- **Stage line by line** without leaving the review: `l` descends into the highlighted hunk,
  `j`/`k` walks its changed lines, and `Space` stages — or unstages — the one under the
  cursor, even inside a single contiguous block. What the index already holds shows dimmed,
  so what is left to take is what stands out. `git add -p`'s `e`, without the patch editor.
- A file completes itself once its last hunk is marked; you never maintain the list by hand.
- **A viewed hunk is a staged hunk.** Marking one stages exactly that region, so the mark lives in
  git's own record of "dealt with, ready to go" rather than in a sidecar file of this app's. Marking
  everything therefore leaves the commit already assembled — review and `git add -p` become one
  pass instead of two. Approve commits it, or you commit in whatever tool you like.
- Persistence comes free: the index survives a quit, a crash, and even deleting the app. So does
  interoperability — `git add -p` in a terminal reads as review progress here, and marks made here
  are visible to every other git tool.
- When code changes, the working tree stops matching the index over that hunk and its mark clears
  itself; untouched hunks stay settled, and reverting the change marks it again. git produces that,
  not a fingerprint this app maintains.
- That's what makes the **review → fix → re-review** cycle work. Once the TODOs have been worked
  off, reopening the repo shows you only what actually moved.

### Edit and annotate in place

- `i` and you're typing into the real file, at the hunk you were looking at.
- One key drops a **review TODO** with a distinct marker already in place — you type only the
  instruction itself. The comment token is Swift's `//`, and every other file gets it too for now.
- The marker is deliberately different from ordinary `TODO`s in the codebase, so a fixer can find
  and clean up exactly the ones this review produced, and leave the rest alone.

## Where it fits

The app is the **human navigation surface** in the middle of a loop, and deliberately nothing else:

```
code gets written  →  you review it here  →  you leave TODOs in the files  →  the TODOs get fixed
                                   ↑                                                    │
                                   └────────── marks reset on what changed ─────────────┘
```

Review findings come from somewhere else, and so do the fixes; those steps happen before and after,
in whatever tool you already use. The app makes the human step in the middle fast.

## How it's built

The review surface knows nothing about where the changes come from. Fetching a diff and writing an
annotation sit behind a single seam — `ReviewAdapter` — and the UI renders only the values it
hands over.

- **`.libGit2`** — the working tree. Reads it against `HEAD`, writes TODOs into the file, and
  stages or unstages a region when you mark one. libgit2 is compiled into the app rather than
  called as `git`: the app is sandboxed, and a child process would inherit the container as
  `$HOME` — your `~/.gitconfig` would silently become a different, empty file.
- **`.gitHubPullRequest`** — PR mode. Same seam, so it is a swap rather than a rewrite: it reads
  a pull request and writes review comments instead of file TODOs. Everything above it — the tree,
  the diff, the marks, the keymap — stays identical.
- **`ReviewAdapter.demo(_:)`** — `DEBUG` only. Hand-written fixtures for the awkward cases (renames and moves,
  changes at the root, changes nested deep in subfolders, binary files) that drive every SwiftUI
  preview and every snapshot test. Every feature ships snapshot tests, so a change to this app
  is reviewable as rendered output and not just as source.

SwiftUI + [The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture),
in a local Swift package with a thin app shell on top. Review state lives in git — the index *is*
the mark store. What the app keeps of its own is small: the folders you granted, your recent
reviews, unjudged proposals from Claude Code, `language-requests.json` and your settings, in Application Support and
`UserDefaults`, plus a GitHub token in the Keychain if you review pull requests. No database.
A local review touches no network at all; the network belongs to PR mode, below the seam and
nowhere else.

## Deliberately not doing

- **Reviewing for you.** The app generates no findings; Claude Code can hand it proposals over a local MCP server, and nothing is posted until you accept it.
- **Applying fixes.** It writes TODOs; something else works them off.
- **Git operations.** No pushing, branching, checkout or discard. Staging happens only through
  the mark, because that is what a viewed hunk *is*, and committing only through Approve on a
  local repository. lazygit remains the porcelain.
- **Team workflow.** No review assignment, no approvals-as-policy. It's a single-user tool.
- **iOS/iPad.** Vim modality plus direct file editing has no touch story.
- **Network access beyond the review.** A local review makes no outbound connection at all,
  and a pull-request review talks to `api.github.com` and nothing else. With Claude Code turned on in
  Settings, the app also listens on `127.0.0.1` for it, an address only processes on this Mac can
  reach. No telemetry, no analytics, no sign-in.

## What it writes

Nothing reaches your repository or GitHub until you press a key for it, and opening a review
writes nothing to your repository or GitHub.

| Review | Key | Writes |
|---|---|---|
| Local repository | `Space` | Stages or unstages the marked region in git's index. A mark that would overwrite content staged only in the index is refused, with the file named. |
| Local repository | `i`, `t` | The file on disk. A save is refused if the lines it changes are no longer what the editor read; ⌘Z undoes one level. |
| Local repository | Approve, ⌘⏎ | A commit of everything staged, with the message you type. It runs through libgit2, so git hooks and commit signing do not run. |
| Pull request | `Space` | Marks finer than a file stay in the app for the session; the file's **Viewed** checkbox on GitHub, which only you see, flips once its last change is marked. |
| Pull request | `i`, `t`, ⌘⏎ | A comment in your pending review on GitHub. Nobody else sees it until you submit; once saved, only github.com can delete it. |
| Pull request | Submit, ⌘⏎ | Your review with its verdict and every pending comment. This publishes them and cannot be undone. |

Proposals from Claude Code stay in the app until you post one with ⌘⏎.

## Roadmap

**Built**

Keyboard navigation, per-hunk, per-run and per-line marking into the index, in-place editing,
one-key review TODOs, the hint bar — and GitHub pull-request review, which arrived as a second
implementation of the same seam rather than as a mode: comments as the annotation sink instead of
in-file TODOs, and marking onto GitHub's own per-file *Viewed* checkbox, which is why the seam
speaks *viewed* rather than *staged*.

**Candidates**

- **Whole-branch review** — everything the branch changed, committed and uncommitted, against the
  merge-base. Held out deliberately: a committed hunk has no index slot to hold a mark, so it
  would need exactly the app-owned mark store that making the index the record removed.
- Further diff ranges — a single commit, an arbitrary range.
- More ways in that survive the sandbox — drag-and-drop onto the Dock icon, Finder's "Open With":
  each is a user-driven grant, which a terminal command could never be (ADR-011).
- Search within the diff; comment syntax beyond Swift.

**Later — understanding the code**

- **LSP:** jump to definition, find references. The thing GitHub structurally cannot do, and what
  makes judging unfamiliar code genuinely possible.
- Full-file view with the diff highlighted in context.
- Syntax colouring beyond the four languages it has, and whole-file fidelity with it — a hunk that
  begins inside a block comment or multiline string is coloured as if it began at top level. The
  fix rides with full-file view, above.

## Install and build

CodeReview is on the [Mac App Store](https://apps.apple.com/app/id6799900907) and needs macOS 26.
To build it yourself, open `App/CodeReview.xcodeproj` in Xcode and set your own team and bundle ID
(the project ships with the maintainer's `DEVELOPMENT_TEAM` and `de.JulianKahnert.CodeReview`); the
logic lives in the Swift package `CodeReviewKit/`.

What the app does lives in the
[manual](CodeReviewKit/Sources/ReviewUI/ReviewUI.docc), page by page. Why it is built this
way, and what each answer replaced, is in the ADRs, which are kept outside
this repository. Build the manual with
`swift package --build-system native generate-documentation --target ReviewUI` from
`CodeReviewKit/`, or read it live at <http://localhost:8080/documentation/reviewui> with
`swift package --disable-sandbox --build-system native preview-documentation --target ReviewUI`.

## License

CodeReview is an open-source hobby project, pursued outside any business activity and released
under the [MIT License](LICENSE). The Mac App Store version costs €9.99; the source is free to build yourself. It carries no advertising and collects no data.

This repository takes no issues and no pull requests. Questions and bug reports go to
support@kahnert.me; as a hobby project there is no promise of an answer or a fix. Fork it if you want
to change something.
