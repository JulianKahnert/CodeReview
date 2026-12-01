# Keep the review up to date

What the review re-reads by itself, and the one key that asks again straight away.

A review is never a snapshot. It is what the local repository, or the pull request, says right now.

## Ask again now

1. Press ⌘R, or use View ▸ Refresh.

It means "ask again, now" on all three surfaces the app has:

| Where | What it asks for |
|---|---|
| A local repository | the changes, re-read from disk |
| A pull request | the pull request, from GitHub, without waiting out the poll |
| The chooser | the waiting pull requests, and the sweep of the recent rows |

⌘R is disabled only when no window is focused, never by what is under review.

The word is **Refresh** and not *Reload*, because a reload promises a full replacement and this asks
for the same review again — the diff and the scroll deliberately hold still. Not *Check for Changes*,
which reads like a software update, and not *Refresh Now*, whose "Now" implies a background poll
nobody otherwise sees. The bare verb is the one word that carries all three surfaces without naming
an object that would need three labels.

## A local repository keeps itself current

You do not have to press anything. An edit re-reads the review — one you made in the app, one your
editor made, one a script made. A burst of writes collapses into a single re-read rather than
flickering through every one of them. Bringing the app forward re-checks as well.

That is why marks behave the way they do: staging something in a terminal shows up here, and
marking something here shows up there (<doc:MarksAndProgress>).

## A pull request is polled

The same, driven by a clock rather than by the file system.

- The host is asked every fifteen seconds.
- The question is a conditional one. An answer of "nothing has changed" costs nothing against your
  rate limit.
- Bringing the app forward asks at once, so a checkbox ticked in the browser lands as you come
  back.
- An answer that has not moved renders nothing at all.

## When a re-read fails

**The review already on screen stays on screen.** A failed read is reported beside it, never
instead of it: a banner reads **Showing the last review**, with the reason beside it.

A locked index, a folder that went away for a moment, a network that dropped — none of them turns a
working review into an error page. The banner goes when a read succeeds again.

A *partly* failed answer works the same way one layer down. Where a pull request's files arrive and
its comment threads do not, the diff updates and the comments you already had stay exactly as they
were — markers, counts and an open popover included — with a banner reading **Showing the changes
without their comments**. Nothing is emptied on the strength of an answer that never came
(<doc:LocalRepositoriesAndPullRequests>).

This is the second read onwards. A review that fails before it has anything to show says so
outright instead — <doc:OpeningALocalRepository>.
