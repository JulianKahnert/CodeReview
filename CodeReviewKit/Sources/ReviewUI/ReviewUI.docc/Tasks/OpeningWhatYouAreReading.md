# Open what you are reading

`o` takes you out of the review and into the thing you are reading — the file in Xcode over a
local repository, the pull request itself on github.com over one.

Some findings are not a one-line fix. `o` is the way out, at the file the diff band names.

## Over a local repository

Press `o`. Xcode opens the file, at the change you were reading rather than at the top of the file:

- in line-mode, the line under the cursor;
- in hunk-mode, the highlighted hunk's first change;
- for a removed line, the line its content was taken out of — a removal has no line of its own in
  the file that is there now.

**The project opens too.** Xcode is told the file and the repository it lives in. With the project
already open, its window moves to the file. With it closed, Xcode opens the project and shows the
file inside it — not a lone document window with no build and no index.

**When the repository is somebody's package.** A repository that another Xcode workspace already
has open — a Swift package an app uses by path, say — cannot be opened a second time, and Xcode
says so instead of showing the file. Two ways out, and the first is automatic:

- **Grant DerivedData once.** In Settings ▸ Locations, choose Xcode's DerivedData folder. From
  then on `o` finds the project that uses the repository on its own and opens the file there, with
  that workspace's build and index behind it — one grant, every repository, every worktree. The
  **Forget** button beside it takes the grant back.
- **Or name the project yourself.** File ▸ **Choose Xcode Project…** names the project `o` opens
  this repository's files in. The choice belongs to that one repository and wins over anything
  found; naming the repository itself hands the decision back.

A Mac with no Xcode installed does nothing.

## Over a pull request

Press `o`. Your default browser opens the pull request's Files-changed tab, scrolled to this file.
The info card's address opens the pull request's own page instead of a file
(<doc:ReadingThePullRequestInfo>).

A pull request's files are on GitHub, not on this Mac, so there is no file here to hand to an
editor — see <doc:LocalRepositoriesAndPullRequests>.

## The path in the diff band

Clicking the path in the diff pane's title band copies it to the pasteboard — a small glyph beside
it confirms what went there — and opens nothing, in either mode.
