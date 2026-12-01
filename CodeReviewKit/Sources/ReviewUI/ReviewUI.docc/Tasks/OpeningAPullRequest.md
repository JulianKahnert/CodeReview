# Open a pull request

Reading a GitHub pull request in the same surface, by address rather than by folder.

Nothing has to be on this Mac. The changes come from GitHub as they are, so any pull request your
token can see is reviewable without a clone, a fetch or a checkout.

## Steps

1. Press ⇧⌘O, or click **Open Pull Request…** in the chooser. The menu item is File ▸ Open Pull
   Request….
2. Type the address into the one field. Two forms are accepted:
   - the pull request's web address, `https://github.com/owner/name/pull/123` — GitHub's own tabs
     on the end, such as `/files`, address the same review;
   - the shorthand `owner/name#123`.
3. Press ↩, or click **Review**.

**Review** stays disabled until what is typed addresses a pull request; the moment it does not, the
card reads *That is not a pull request address.* Only `github.com` is addressable. **Cancel**, or
`Esc`, closes the dialog without opening anything.

If no token is stored yet, the token prompt comes first and the review opens as soon as it is
saved — see <doc:SettingUpAGitHubToken>.

The review replaces whatever that window held, and the pull request joins the chooser's list like
any other review: <doc:ReopeningARecentReview>.

## From the chooser's Your Turn and Waiting

Your own open pull requests are in the chooser too, split by whose move it is. **Your Turn** holds
the ones that need you, followed by the review requests you have not answered (below); **Waiting**
holds the ones that wait on someone else. **Your Turn** comes first, then **Waiting**, then
**Recent**. Every one of your open pull requests is listed, with no cap; a group with none keeps its
header over one line — *Nothing needs you right now*, *Nothing is waiting on someone else*.

A pull request is yours to move when any of these holds — a reason to act always outweighs a reason
to wait, so an approved pull request with auto-merge on and a conflict is still yours:

- it is a draft;
- it has an unresolved comment, a bot's included;
- it conflicts with its base branch, is behind it, or a check failed;
- nobody has been asked to review it, and nobody has reviewed it;
- somebody reviewed it — requested changes, approved or commented — and auto-merge is off.

Otherwise it waits: on its requested reviewers, or, with auto-merge on, on GitHub. Inside **Your
Turn** the pull request with changes requested comes first, then approved, then commented, then the
ones nobody has reviewed, and drafts last.

Each row is the chooser's pull-request row (<doc:ReopeningARecentReview>): `name#123` and the title,
with a bar that is green for open and grey for a draft. The line under them says why the row is in
its group, in this order:

| Reason | When |
|---|---|
| *Draft* | it is a draft |
| *Conflicts with* base | it cannot merge into its base branch as it stands |
| *CI failing:* check | a check failed — named where GitHub names one |
| *CI running* | checks have not finished |
| *Behind* base | its base branch has moved on since |
| *Auto-merge on* | GitHub will merge it once it can |
| *Ready to merge* | approved, checks passing, no conflict, not behind, no unresolved comment, and auto-merge off |
| *Review by* name | who left its human review |
| *No reviewer requested* | nobody has been asked, and nobody has reviewed it |
| *Awaiting review* | a reviewer has been asked, and nobody has reviewed it yet |

A draft says nothing about merging or reviewing: it is not offered for either yet.

Beside the reasons, a column of its own shows the pull request's **human review**: the strongest
latest review a person left on it — *Changes requested*, then *Approved*, then *Commented* — or *No
review*, each with its icon and colour. A bot's review never sets it, Copilot's included: an
automated comment does not read as a colleague's verdict. Nor does the pull request's own author:
answering a comment in a thread leaves a review in the author's name, and that is no verdict either. Under it, in red, are the unresolved
comments — *1 unresolved comment*, *3 unresolved comments* — and those count a bot's too, because
they still want an answer.

At the trailing edge is how long ago it last changed, in calendar days — *today*, *yesterday*,
*2 days* — so a pull request from Monday afternoon reads *2 days* on Wednesday morning.

Opening a row opens its review in the same window, through the same door as ⇧⌘O. Its context menu
opens the pull request on GitHub instead.

Both groups are asked for whenever the chooser appears, when the app is brought forward with the
chooser up, and on ⌘R — never on a timer. Like **Your Turn**, **Waiting** holds its place with a
spinner from the moment the window opens, so **Recent** does not jump when the rows arrive. With no
token, no network, a spent rate limit or a host that said no, neither group is there, and nothing
says why: the chooser is the one without them.

Per pull request the chooser reads at most 100 review threads, 100 reviews and 50 checks. A pull
request beyond that can count fewer unresolved comments than it has, or miss the failing check's
name.

## From the review requests in Your Turn

The open pull requests somebody has asked you to look at sit in **Your Turn**, after your own pull
requests: most recently updated first, at most twenty rows. Each row is `name#123` and the pull
request's title, with *Review requested by* and who asked under them — the person who asked you, or
the team you were asked through; where GitHub no longer names anyone, just *Review requested*.
Beside it is the same review column your own pull requests have — the human review, or *No review*,
and the unresolved comments under it — so the column lines up down the whole group. At the trailing
edge is how long ago it last changed, in calendar days, as for your own pull requests. Opening a row goes through the same door
as ⇧⌘O, and its context menu opens the pull request on GitHub.

A row's bar is green where the pull request is open and grey where its author has not offered it
yet — the search only ever answers with open ones, so those are the two colours a review request has
(<doc:ReadingThePullRequestInfo>).

**Your Turn** holds its place while the chooser asks: its header with a spinner under it, from the
moment the window opens. The rows arrive under that header and push **Recent** down.

Once the answer is in, with no token there are no review requests at all — no empty state, no
invitation to sign in. The same for every other refusal there is: no network, a spent rate limit, a
host that said no. Nothing about that list is written down, so it is asked for again whenever the
chooser appears, and again when the app is brought forward with the chooser up.

There is no equivalent for a local repository, deliberately: nobody requests a review of an uncommitted
diff. The way to one stays ⌘O and the **Recent** list — <doc:OpeningALocalRepository>.

## From the clipboard

Copy a pull request's address, switch to CodeReview, and it offers to open it. The card names it
by its title over `owner/name #123`, or the address alone where no title
could be read, with the state in the glyph's colour — and ↩ opens it. **Cancel**, or `Esc`,
dismisses it, and that address is not offered again until you copy something else.

A pull request already open in one of your windows is not offered, whichever of GitHub's tabs the
copied address ends on. Nothing else on the clipboard is: not a repository, not an issue, not a
folder.

macOS asks once, in its own alert, before CodeReview may read the clipboard. Declining simply means
no offers. Settings ▸ General ▸ **Watch the clipboard for pull requests** turns the offer off and on
— it is on to begin with.

## At launch

A pull request can also be named when the app starts, instead of opening the chooser. See
<doc:LaunchArguments>.

## Next

- <doc:CommentingOnAPullRequest> — comments, suggestions and submitting the review.
- <doc:LocalRepositoriesAndPullRequests> — what the two modes answer differently, and what a host can
  withhold.
