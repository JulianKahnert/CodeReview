# Installing CodeReview

Where to get the app, what it needs to run, and what the first launch asks of you.

CodeReview is on the **Mac App Store**:
[apps.apple.com/app/id6799900907](https://apps.apple.com/app/id6799900907). It needs macOS 26 or
later and an Apple Account. Updates arrive through the App Store.

> Note: Pre-release builds, when there are any, go out through
> [TestFlight](https://testflight.apple.com/join/bJQhUAFQ). Building the app from
> [its source](https://github.com/JulianKahnert/CodeReview) also works with your own team and
> bundle ID; the README says how.

## What it needs

| | |
|---|---|
| System | macOS 26 or later |
| Account | none for a local repository; a GitHub token for a pull request |
| Network | none for a local repository; `api.github.com` for a pull request |

The app is sandboxed. It reads and writes only the folders you hand it through the open panel, plus
its own container — see <doc:OpeningALocalRepository> for what a grant covers, and
<doc:WhatTheAppDeliberatelyCannotDo> for what it will not touch at all.

## Where it comes from

The Mac App Store is the one channel, and TestFlight is that channel's pre-release half — the same build,
the same signing, the same sandbox. Shipping outside it as well would mean two signings, two
artefacts and two kinds of bug report, which a single-user keyboard tool does not need.

## The first launch

The app opens on its chooser with nothing in it — **Recent** offers an example repository. Nothing else is asked for: no
sign-in, no setup, no preferences to fill in first. Click **Open Repository…** and the review is on
screen.

A token is asked for at the moment it is first needed, which is the first pull request you open. See
<doc:SettingUpAGitHubToken>.

## Next

- <doc:YourFirstReview> — the whole loop once, start to finish.
- <doc:OpeningALocalRepository> — pointing the app at a repository.
