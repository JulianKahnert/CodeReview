# Open reviews from the terminal

Handing the app a folder from a shell, the way `fork .` or `code .` do.

## The one line

CodeReview ▸ **Copy Terminal Command…** opens a card with one line to paste into `~/.zshrc`. The
same line is in **Settings ▸ General ▸ Terminal**: the menu item needs a review window in front,
the settings pane does not.

```
alias codereview='open -b de.JulianKahnert.CodeReview'
```

Clicking the line copies it; **Done** closes the card. Nothing is installed — a sandboxed process
cannot write outside its own container, so the whole of "setup" is one line in a shell's own
configuration file (ADR-011).

## The three forms

| Command | What happens |
|---|---|
| `codereview .` | opens the current directory as a review |
| `codereview <path>` | opens that folder as a review |
| `codereview` alone | launches the app, or brings a running one to the front — the same as clicking its Dock icon |

A relative path resolves against the terminal's own working directory — a fact about `open`, not
about this app. `codereview <file>` is not refused by `open`: naming the bundle id outright bypasses
the usual document-type filtering, so `open` accepts it and the app comes to the front, sometimes
with a window of its own. The app itself ignores the file — nothing to review was named, so that
window shows the ordinary chooser.

## The same door, three ways in

A folder handed over this way opens exactly as one chosen through the open panel does — Finder's
**Open With ▸ CodeReview** and dragging a folder onto the Dock icon fire the identical event, only
starting from the Finder rather than a shell. Finder's own default handling of folders is
unchanged: none of the three make CodeReview the app a folder's own double-click opens.

A window sitting on the chooser becomes the review — no second window appears. A window already
holding a review is never replaced; the folder opens in a new window instead, and when several
windows are on the chooser the frontmost one is the one taken — see
<doc:WorkingInSeveralWindows>. A launch naming several folders at once opens only the first of them.

A folder that is not a repository, or one whose top level was never chosen, degrades exactly as the
open panel's own choice does: a card asks for the missing folder, or the review reports it is not a
git repository — see <doc:OpeningALocalRepository>.

## On a pull request

Nothing here changes. `open -b de.JulianKahnert.CodeReview --args --pr <url>` still opens that pull
request, exactly as it always did (<doc:LaunchArguments>), and ⇧⌘O inside the app remains the other
way to one — see <doc:OpeningAPullRequest>. The alias takes a pull request's address as well:
`codereview https://github.com/owner/name/pull/123` opens it the way ⇧⌘O does.
