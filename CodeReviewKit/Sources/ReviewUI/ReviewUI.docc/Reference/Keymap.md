# Keymap

Every key the review answers to, what each one does, and which layers silence it. The chooser in
front of the review has a small keymap of its own — see <doc:ReopeningARecentReview>.

A key is a single press. A key with a modifier held on it is a *different* key, which is why
⌘-combinations reach the menu bar instead of the review — those are in <doc:MenuBar>.

## The keys

| Key | Also | What it does |
|---|---|---|
| `j` | `↓` | the next file, hunk, change line or comment — whichever the keyboard is on |
| `k` | `↑` | the previous one |
| `l` | `→` | one step in: the file list, then the diff, then the hunk's lines (a collapsed file expands first) |
| `h` | `←`, `Esc` | one step out |
| `Esc` | | one step out — and from the file list, out of the review, which `h` and `←` do not |
| `↩` | | in the file list, cross into the diff; on a hunk, fold or unfold it; on the verdict card, send |
| `Space` | | mark the file, the hunk or the run — or stage the line under the cursor |
| `i` | | edit the hunk — from a file row, the top of the file. On a pull request: comment on the hunk with its lines as a suggestion, on the file from a file row, or answer the comment under the cursor, or edit the proposal under it |
| `t` | | leave a review TODO above the change — from a file row, at the top of the file. On a pull request: comment with prose alone |
| `f` | | show only the files you have not viewed, or all of them |
| `/` | | find a file in the list by name |
| `o` | | open the file in Xcode, at the line you are reading. On a pull request: open the pull request on github.com, at this file |
| `c` | | show this file's comments — a pull request only |
| `x` | | reject the proposal under the cursor in the comments popover — a pull request only |
| `r` | | switch between the whole pull request and what is new since your last review — a pull request only |
| ⌘⏎ | | keep what you are typing — in the comments popover, accept the proposal or tick off the hint under the cursor — or, with nothing open, submit the review (a pull request only) |
| `?` | | show or hide the shortcuts overlay |
| `⌃j` | `⌃↓` | scroll the diff down half a pane |
| `⌃k` | `⌃↑` | scroll it back up |

`Esc` is the cancel key everywhere, including inside an editor and a comment composer: it throws
away what you typed, at once, with no confirmation and no second press. ⌘⏎ is what keeps it. The
same pair works on both, so there is one thing to learn.

Holding a key asks again, these aside. `Esc`, `h` and `←` unwind one ring per press; `?`, `c`, `f`,
`/`, `r` and ⌘⏎ each cross a layer, flip a list or spend something, so a held key does them once.

## What each layer leaves live

Layers stack over the review, and `Esc` unwinds exactly one ring. Under the topmost layer every
other key is inert — the half-page scroll included.

| The layer on top | What still answers |
|---|---|
| The guided tour's welcome card | `Esc` to close it |
| The shortcuts overlay | `?`, and `Esc`, `h` or `←` to close it |
| The **Submit Review** card | `j` and `k` to choose, `↩` to send, `Esc` to go back |
| Its comment box | ⌘⏎ sends the review, `Esc` goes back to the rows and keeps what you wrote; everything else is typing |
| A comment composer | ⌘⏎ keeps the draft, `Esc` throws it away; everything else is typing |
| The comments popover | `j`, `k`, `i`, `c`, ⌘⏎ on a proposal or a hint, `x` on a proposal, and `Esc`, `h` or `←` to close it |
| An open editor | ⌘⏎ writes the edit, `Esc` throws it away. Every other keystroke is text |

A line cursor is a mode rather than a layer (<doc:TheThreeModes>), and it narrows the keys as well:
everything answers except `↩`, because a fold belongs to the hunk one ring further out.

Over a local repository, `c` and `r` are not bound at all: there is nothing to comment on and no earlier
review to measure from. ⌘⏎ is bound there, and with nothing open it opens the same card with
**Approve** as its one choice — a commit of what you marked viewed, worded in the box.

## The hint bar

The band along the bottom names the keys for the layer the keyboard is in, and changes with it.

| The keyboard is on | The bar reads |
|---|---|
| The file list | `j/k` `↓/↑` files · `↩` diff · `space` viewed · `i` note · `f` filter · `/` find · `esc` reviews · `?` keys |
| The file search | `↩` keep · `esc` clear |
| The diff | `j/k` `↓/↑` hunks · `space` viewed · `i` edit · `⌃j/⌃k` `⌃↓/⌃↑` scroll · `esc` back · `?` keys |
| A line cursor | `j/k` `↓/↑` lines · `space` stage · `i` edit · `esc` back · `?` keys |
| An open editor | `esc` discard · `⌘↩` save |
| The comments popover | `j/k` `↓/↑` comments · `i` reply · `esc` close |
| The comments popover, on a proposal | `j/k` `↓/↑` comments · `i` edit · `esc` close · `⌘↩` accept · `x` reject |
| The comments popover, on an outdated proposal | `j/k` `↓/↑` comments · `esc` close · `x` reject |
| The comments popover, on a hint | `j/k` `↓/↑` comments · `esc` close · `⌘↩` done |
| A comment composer | `esc` discard · `⌘↩` save |
| The **Submit Review** card | `j/k` `↓/↑` choose · `↩` submit · `esc` cancel |
| Its comment box | `esc` back · `⌘↩` submit |
| The pull request's card | `j/k` `↓/↑` scroll · `esc` close |
| The shortcuts overlay | `esc` close |

The `?` chip is a button: clicking it opens the overlay, exactly as the key does. Every other chip
is a label. The bar's trailing half is deliberately empty — nothing is named there.

## The shortcuts overlay

`?` puts the whole keymap up over the dimmed panes, headed **Keyboard Shortcuts**. The review
underneath goes inert until the overlay is closed — with `?`, with `Esc`, or with a click anywhere
on it. Help ▸ Keyboard Shortcuts opens the same overlay.

Its headings are the places a key belongs to: **Anywhere** first, then **Changed Files**, **Diff**,
**Line staging**, **Comments**, **Editing**, **Pull request**, and a last one, **Menu bar**,
carrying six of the menu bar's shortcuts. Every key the review answers to is listed there; the menu
bar's full list is in <doc:MenuBar>.
