# Review with Claude Code

Letting Claude Code read a pull request beside you and hand you its findings as comments you accept, change or turn down.

## Turn it on

1. Open **Settings ▸ General** and switch on **Let Claude Code propose comments**. The app starts listening on `127.0.0.1`, port 17234 — an address only processes on this Mac can reach — and the line under the switch reads **Listening on 127.0.0.1:17234**. If another app holds the port, that line says so instead, and if the listener stops on its own later, the line says why while Settings is open.
2. Click the line at the foot of the **Claude Code** section to copy it, and run it once in a terminal:

```
claude mcp add --transport http codereview http://127.0.0.1:17234/mcp --scope user
```

Claude Code lists CodeReview among its tools from then on. The app cannot write Claude Code's configuration itself, which is why the line is yours to run. The switch stays as you left it across launches, and with it off nothing listens.

## What Claude Code can do

Claude Code can:

- see which pull requests are open in CodeReview's windows;
- open one: a window on the chooser takes the address, or a new window does when every window holds a review;
- read the files a review shows, which of them you have marked viewed, and the lines the diff shows;
- read the comments on the pull request, and what it has proposed before — rejected proposals included;
- propose a comment to the author at a line, on a file, or as a reply to a thread, with a suggestion where it has one;
- propose a hint to you instead, for something you should check yourself;
- change the words of a proposal you have not judged yet, or take it back.

It posts nothing and marks nothing viewed, and it does not submit the review. Everything it writes is a proposal in the app, and a pull request is the only review it can write to.

## Judge what it proposes

Press `c` to open the comments on a file. Claude Code's proposals sit among the comments of people, as threads by **Claude**, and each carries chips:

| Chip | Meaning |
|---|---|
| **Proposal** | a comment for the author, waiting for you |
| **Hint** | a note for you, which never leaves the Mac |
| **High**, **Low** | the priority Claude Code gave it; medium carries no chip |

An open proposal colours the marker on its line the way an unsent draft does, and at one line the high ones come first.

| Key | On a proposal for the author | On a hint |
|---|---|---|
| ⌘⏎ | post it to your pending review, as if you had typed it | tick it off |
| `i` | open it in the composer to change the words, then ⌘⏎ posts them | — |
| `x` | reject it | — |

Posting a proposal puts it on your pending review exactly like a comment of your own, suggestion included, so it goes out with the review. If GitHub refuses it, the words come back into the composer with GitHub's sentence, and the proposal stays where it was.

A proposal whose line has changed under it reads **Outdated** and only `x` acts on it; it hangs on the line again once the lines are back. A rejected proposal and a ticked-off hint leave the popover, and Claude Code can still read that you turned them down, so it does not propose them again.

## Submit

The verdict card (<doc:CommentingOnAPullRequest>) names what is still open, for example **Still open: 2 proposals, 1 hint. Submitting clears them.** Proposals are kept per pull request on this Mac, so quitting the app does not lose them, and a submitted review empties them.

## See what Claude Code asked

Every call Claude Code makes is written to the macOS log at debug level, with its arguments and the app's answer. The log keeps none of it unless you stream it, so run this in a terminal before you start:

```
/usr/bin/log stream --level debug --predicate 'category == "mcp"'
```

A line with → is the call as Claude Code sent it. A line with ← is the app's answer: `ok` or `error`, how many milliseconds it took, and the text Claude Code received.

## What stays on your Mac

Nothing Claude Code proposes reaches the pull request until you accept it, and the port answers to this Mac alone. <doc:WhatTheAppDeliberatelyCannotDo> says what else the app keeps to itself.
