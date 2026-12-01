# Set up a GitHub token

Giving the app the one credential a pull request needs, and where it keeps it.

A local review needs no token, no account and no network. Everything here is about reviewing
a pull request — see <doc:OpeningAPullRequest>.

## Steps

1. Open a pull request. With no token stored, the prompt appears before the review does, headed
   **GitHub token**. Settings ▸ Accounts ▸ **GitHub Token** takes one at any time instead, with
   no review waiting behind it — see *Replace a token that has stopped working* below.
2. If **Use GitHub CLI Token** is on the card, click it. The app reads the command line tool's
   token once, saves it, and opens the review. You are done.
3. Otherwise paste one. Mint a **fine-grained personal access token** on GitHub with the three
   permissions the card names — **Pull requests: Read and write**, **Contents: Read**,
   **Metadata: Read** — then paste it into **Personal access token** and press ↩, or click **Save**.
4. The review you asked for opens as soon as the token is stored. **Cancel** leaves it unopened and
   stores nothing.

Signed in to the command line tool in your own terminal? The row below the field holds the command
that prints a token: click `gh auth token` to copy it, run it in your terminal, and paste what it
prints. That row is always there, whether or not the button above it is.

> Note: The button appears only where the app found a tool it can actually launch. Under the sandbox
> that launch can be refused, and then no button is offered rather than one that could only fail.

## Where the token is kept

- **The Keychain, and only the Keychain.** It is stored as a generic password under the service
  `de.JulianKahnert.CodeReview.github-token`, for the account `github.com`.
- **Two environment variables are read first**, in this order: `CODEREVIEW_GITHUB_TOKEN`, then
  `GITHUB_TOKEN`. Whichever is set wins over the stored one. Saving always writes the Keychain.
- The token is never logged, never part of an error message and never put on the pasteboard. The
  one thing this app ever copies for you here is the command, which is public knowledge.

The reasoning behind the token being the whole of the auth story is in
ADR-012.

## When it does not work

| What you see | What happened |
|---|---|
| The prompt stays up with a warning under the field | The Keychain refused the save, or the command line tool had no token to give. The message is whichever of the two said so, verbatim. |
| A review that will not read: "github.com refused the request: there is no usable token for it." | A token is stored, and the host will not take it — revoked, expired, or without the permissions above. |

The tool's token is **copied, not referenced**: a later logout, rotation or revocation reads here
exactly as a revoked token would. Nothing about the tool's own state reaches the app after the
click.

## Replace a token that has stopped working

There are two ways back to the prompt, and both save into the same Keychain item.

- **The review asks.** A pull request the host refuses raises the prompt again, over the review that
  could not be read. It asks **once per failing load, not once per poll**: cancel it and it stays
  gone however long the review keeps failing, and it asks afresh only once a read has worked in
  between. Saving a replacement reloads that review with the new credential.
- **You ask.** Settings ▸ Accounts ▸ **GitHub Token** takes a new one whenever you want — for a
  token you already know has been rotated. Nothing is waiting behind that one: saving stores it and
  opens no review. The section says whether a token is stored, offers **Use GitHub CLI Token**
  where the app can run the tool, and holds the same `gh auth token` row the prompt does.

Cancelling is an answer, not a postponement. The review stays on screen with its banner, so the
reason is still readable; the section in Settings is still there; and a token saved later is picked
up by the next read, without reopening anything.

### When the chooser says so

When no token is stored, the chooser's **Your Turn** group holds a tip instead of rows.
**Set Up a Token…** opens Settings at Accounts; closing the tip is an answer, and it stays closed.

Nothing is ever deleted here. Saving overwrites the stored token, so there is no sign-out to find.

> Important: An environment variable still wins. With `CODEREVIEW_GITHUB_TOKEN` or `GITHUB_TOKEN`
> set, a replacement is written to the Keychain and then ignored, and the review goes on failing.
> Unset it and try again. An app launched from the Finder or the Dock inherits no shell exports, so
> this bites in a terminal or on CI, not in normal use.

None of this touches a local review: it reads git on this Mac, needs no credential, and has
nothing to replace — see <doc:OpeningALocalRepository>.
