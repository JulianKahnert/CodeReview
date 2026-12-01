# Read the pull request's info

The **state badge** at the leading edge of the toolbar opens what the pull request says about
itself: its description, and the facts that decide whether it can land.

The badge is the headline fact about the pull request itself. It is a circle-stroked pull-request
glyph, tinted by the state the pull request is in — grey for a draft, green for an open one, purple
for merged, red for closed — and what it announces to a screen reader names that state in words, so
the colour never carries it alone.

The glyph at the trailing edge of the toolbar, beside the review's progress, is the headline fact
about the pull request's *review*: approved, changes requested, review required, no decision yet, or
could not be read. Review required and no decision
yet share a quiet tint and are told apart by their glyph; pointing at it names the reading in words,
the same as the badge.

Everything here is about the pull request under review. Over a local repository neither the badge nor
the glyph is there at all — there is no pull request to describe
(<doc:LocalRepositoriesAndPullRequests>).

## Open it

Click the **badge** at the leading edge of the window's toolbar. The card opens over the review, on
top of both panes.

The badge is a pointer affordance on purpose: the card is read once per review rather than being a
step of the loop, and every key on this surface is spent on the loop.

While the card is up the review is still: `j`/`k` scroll its description, `Esc` closes it, and every
other key is silent until it does.

## What it says

The title, with `owner/repo #123` sitting under it, who opened it and which branch is going into
which, and the labels — then one row per fact:

| Row | What it says |
| --- | --- |
| **State** | Draft, Open, Merged or Closed. |
| **Merge** | Why it can or cannot land: ready to merge, blocked, behind the base branch, conflicting, checks not passing. |
| **Review** | Approved, changes requested, review required — the *pull request's* decision, never who gave it. |
| **Checks** | Whether the head commit's checks are passing, failing, running, or absent. |
| **Auto-merge** | Off, or on with the merge it will perform. |
| **Conflicts** | None, yes, or not yet computed — GitHub works this out after the fact. |

The labels sit on one line, in the colours their repository gave them; more of them than the card
is wide and the line scrolls sideways. A pull request carrying none says so. Clicking
`owner/repo #123` opens the pull request on github.com.

Under them is the description, as basic markdown: emphasis, code and links. Images are deliberately
not fetched, and a description that does not parse is shown exactly as its author typed it. A pull
request with no description says so.

**A row is never left out.** Where the host would not answer, the row reads *Could not be read* —
which is not the same statement as "nothing is blocking this" (<doc:LocalRepositoriesAndPullRequests>).

## It stays current

The review re-reads every fifteen seconds, and these facts come with it. An approval landing or CI
turning red reaches the open card within one cycle, without ⌘R and without reopening anything
(<doc:KeepingTheReviewUpToDate>).

Submitting your own verdict does not wait for that cycle: the app asks again at once, and the
toolbar's glyph turns to a spinner until the answer lands — the same spinner ⌘R and the first read
of a pull request show.

## The window and the chooser

The window is named after the pull request's own title, with `owner/repo #123` underneath — which is
what tells two reviews apart in the Window menu (<doc:WorkingInSeveralWindows>).

The chooser's rows carry the same states as the colour of the bar at their leading edge: grey for a
draft, green for open, purple for merged, red for closed (<doc:ReopeningARecentReview>).
