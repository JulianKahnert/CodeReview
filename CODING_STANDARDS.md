# Coding standards

What code in this repo has to look like. Read it before writing code; a reviewer checks a diff against it.

## Shared standards

Shared standards are generated from the maintainer's private notes into `docs/coding-standards/` and never edited in the repo: [docs/coding-standards/readme.md](docs/coding-standards/readme.md).

<!-- BEGIN shared file list: written by sync-coding-standards.py -->
- [`docs/coding-standards/general.md`](docs/coding-standards/general.md)
- [`docs/coding-standards/logging.md`](docs/coding-standards/logging.md)
- [`docs/coding-standards/macos-design.md`](docs/coding-standards/macos-design.md)
- [`docs/coding-standards/readme.md`](docs/coding-standards/readme.md)
- [`docs/coding-standards/swift-deprecations.md`](docs/coding-standards/swift-deprecations.md)
- [`docs/coding-standards/swift-testing.md`](docs/coding-standards/swift-testing.md)
- [`docs/coding-standards/swift.md`](docs/coding-standards/swift.md)
<!-- END shared file list -->

## This repo

### Who may import what

(ADR-004) `Models` imports Foundation, CryptoKit, Synchronization and
swift-dependencies — nothing else. `ReviewAdapterLocal`, `ReviewAdapterGitHub` and
`ReviewAdapterDemo` each import `Models`, and never one another. `ReviewMCP` imports `Models`,
swift-dependencies, the MCP Swift SDK, Network, Synchronization and OSLog, and only the app target
links it. `ReviewUI` imports `Models`, `SourceLexing`, TCA and `ReviewAdapterDemo` (previews only) —
never a live adapter. Only the app target sees both live adapters at once, in
`App/CodeReview/CompositionRoot.swift`, the one place `ReviewAdapter.liveValue` is registered.

### The one architectural rule

`ReviewAdapter` is the seam between the review surface and the changes under review.
Views and reducers render what it returns; **nothing above it may call `git` or reach the
network**. A working tree is `.libGit2`, which reads and writes it in-process through the
library and spawns nothing; PR review is a second implementation of the same seam, which only
works as long as that rule holds.

**The repository is never read by a child process, and no new one may be added** — the app is
sandboxed, and a child inherits the container as `$HOME`, so `~/.gitconfig` silently becomes a
different, empty file (ADR-007). The one subprocess left is `GitHubCLI`'s `gh auth token`
below the seam (*Set up a GitHub token*), and it is written to be refused: `probe` runs
`gh --version` first, so where the sandbox denies the launch the handover is simply not offered.

`.demo` (DEBUG only) serves every preview and snapshot test. When something looks wrong,
check it against `.demo` first — that separates a UI bug from a git bug.

### Every feature is designed for both modes

There are two reviews behind the same seam: a **local working tree** and a **GitHub pull
request**. Brainstorming, planning or implementing a feature is not done until *both* have
an answer — "how does this behave in a PR?" is asked in the same breath as "how does this
behave locally?", not discovered later by a reviewer who opened a PR and found a dead key.

Every feature lands in one of three shapes, and the shape is a decision to state, not a
detail to leave open:

- **The same in both**, because it is about the diff and the diff is the diff — hunk motion,
  marking, folding, syntax colouring.
- **Deliberately absent in one**, because the mode cannot honour it. Then the affordance
  *degrades*, it does not break: the diff band's path opens the file in Xcode locally, and in
  a PR it only copies, because those files are on the host and there is nothing to open.
  Say which mode loses it and what it does instead.
- **A different shape per mode**, because the same intent needs different mechanics — marking
  writes the index locally and a review comment on a PR.

A capability that only ever ran locally is a capability whose PR behaviour was never decided.
Write the answer down where the feature is described — the manual page says what each mode
does — and give the mode-specific behaviour its own test.

### No logic in the views

A pane renders content resolved in the state: each pane gets one array of resolved row
values (`fileContents`, `hunkContents`), the state decides what state a row is in, the
`Theme` decides what that looks like, and the view only lays it out. User-facing strings
stay in the view layer, and the `resolved_pane_content` SwiftLint rule enforces what a view
body may and may not do. When a view needs a new semantic,
add a field to `FileContent`/`HunkContent` instead of deriving it in the view.

### Every key lives in `ReviewFeature.keymap`, and nowhere else

A new keyboard shortcut is **a new row in `ReviewFeature.keymap`** — never a new `.onKeyPress`
modifier. `ReviewView` installs exactly one handler over `KeyInput.bound`, and the only key
logic left in it is asking `state.handles(_:repeated:)` whether to swallow the press. What a
key *means* is the reducer's, through `State.dispatch(for:)`, which is also the one place a
layer has its say: insert silences everything but `Esc` (ADR-010), the `?` overlay
silences everything but the keys that close it (ADR-008). Put a guard anywhere else and
the keys that bypass the reducer — the half page (ADR-008) — slip past it.

Two tables, and the split is deliberate (ADR-008):

- **`ReviewFeature.keymap`** says what a key *does*: `[KeyInput: KeyDispatch]`. `KeyInput` is
  the key plus the modifiers that change its meaning (⌃⌥⌘ — shift, caps lock and the flags
  AppKit puts on the arrows are dropped at the boundary). A modified key is a *different* key,
  which is what keeps ⌘-combinations reaching the menu bar.
- **`KeyLegend`** says what the app *tells you* about a key: the hint-bar label per context and
  the `?` reference's prose per heading. It reaches the keys by naming `KeyInput`s, never by
  restating what is bound — the caps come from `KeyInput.cap`. **A bound key with no
  `KeyLegend` entry is invisible to the `?` reference**, and `KeyLegendTests` is what catches
  it: it holds the two tables' key sets against each other. Keep it that way; a legend that
  declared its own bindings could not be checked against anything.

Whether a held key repeats belongs to the *dispatch* (`KeyDispatch.repeats`), not to
`KeyInput`: the phase is a fact about a press, read once at the `onKeyPress` boundary. Only
`?` and `ascend` refuse the repeat, because they cross a layer (ADR-008).

The `?` reference is an **overlay in the view hierarchy, not a sheet** (ADR-013): a sheet
is a separate window that the snapshot strategy's `cacheDisplay` cannot capture, so it would
ship without a reference image. Do not "upgrade" it to a sheet.

⌘-shortcuts that belong to the menu bar are `KeyLegend.MenuItem`s: described, bound to
nothing. Never give a menu item the same key equivalent as a review binding — a menu shortcut
fires ahead of the responder chain and takes the key away from the review.

### The manual is kept current — it is part of the feature

The catalogue at `Sources/ReviewUI/ReviewUI.docc` is the **manual**, written for somebody using
the app, in four kinds: `Start/` walks a first review, `Tasks/` is one page per thing you do,
`Reference/` is what you look up, `Understanding/` is why the app behaves as it does — plus
`FAQ.md`. The **ADRs**, which live in the maintainer's private notes, are written for somebody changing it: one page per structural
question, indexed in a hub page there.

The manual **MUST** be updated in the same change that adds, changes or removes a feature. A feature
is not done until the manual describes what it now does. A page says what the reader can do and
what happens — the key, the menu item, the result — never how the interface performs it underneath.
A known limitation is an issue to file, not a manual paragraph.

A decision earns a **new ADR** in the private notes, added to the hub's index in the change that makes
it, only when it clears all four gates ADR-001 states in full: hard
to reverse, surprising without context, a real trade-off, and binding on code the change does not
touch. Most changes clear none of them. Nothing earns an ADR for how something looks, for wording,
for one view's or file's internals, for an SDK-bug workaround, or for a known limitation — those
belong in the PR description, in an issue, or nowhere. An ADR whose answer changes is **edited** —
today's answer first, the earlier one moved down into its `## Verworfene Alternativen` as **one line per
superseded answer, never a paragraph**. That reverses the numbered log's append-only guarantee on
purpose: an ADR page is read on its own, so it has to state what is true now, and its history
section is where the answer it replaced survives.

The manual rule is enforced, not trusted. Every capability is a `Feature` tag in
`Tests/ReviewUITests/FeatureTags.swift`, `FeatureManual.pages` beside it declares which manual
page describes each tag, and `FeatureCoverageTests` holds the three against each other — the same
shape as `KeyLegendTests` holding the keymap against the legend. So a new capability is three things
landing together, or the suite stays red:

1. a `Feature` tag in the registry,
2. a test carrying `.tags(.thatFeature)`, and
3. a row in `FeatureManual.pages` naming a page that exists and describes it.

Name the three modes **file-mode / hunk-mode / line-mode** everywhere — code, comments, pages,
commits — never scope/level/selection (the glossary is `Understanding/TheThreeModes.md`).

### Code conventions

- **Comments are written for a human reading this file later — not for an AI, and not to
  prove the work was thought about.** The default is **no comment**. Most code needs none:
  a good name and a small function say it already.
- **Two lines is the maximum.** More than two needs a reason you could defend out loud —
  a trap that has already cost someone a day, an invariant no signature can express. Those
  are rare; if it happens twice in one file, the file is the problem. **Reasoning that needs
  a paragraph is not a comment**: it goes in an ADR in the private notes and the
  comment shrinks to a pointer — `(ADR-003)`.
- Comment only what the code cannot show: an invariant, a trap, a non-obvious *why*. Never
  restate what the next line does, never justify why a change is correct (that is the pull
  request's job), never narrate the history of an implementation, and never re-explain in a
  comment what an ADR already says — cite it instead.
- The same cap applies to doc comments (`///`). A one-line function does not get a six-line
  doc comment; if the API needs that much explaining, fix the API or the name.
- Swift 6 language mode, `nonisolated` default isolation. Annotate `@MainActor` only
  where something is genuinely UI-bound; do not spray it to silence a diagnostic.
- No force-unwraps or force-tries outside tests (SwiftLint enforces it).
- **Colours and fonts come from `@Environment(\.theme)`, never from a literal.** The
  palettes are `fileprivate` to `Theme.swift`, so there is no other way to reach one —
  each root writes it once with `.environment(\.theme, .resolved(for: colorScheme))`
  (`AppView` for the app, `PreviewCatalog` and `ThemedPreview` for previews); add a
  measurement to `Theme.Metrics` only when two components have to line up; padding a
  single view owns stays at that view.
- **`Theme.Fonts` holds text styles, not `.system(size:)`** — `.body`, `.headline`,
  `.callout`, adjusted with `.weight()` and `.monospaced()` — so type follows the system
  setting instead of a number this app picked.
- English for code, comments and commit messages.
- Every user-visible string is a naming decision — the manual page for that feature is where
  the app's word for a thing is settled, so a new string and its page use the same one.

### Definition of done

TestStore tests green · snapshot references current and committed · SwiftLint clean from
the repo root · builds with no warnings · **the manual updated and `FeatureCoverageTests` green**
(the capability has a `Feature` tag, a tagged test and a `FeatureManual.pages` row naming a page
that describes it) · both doc archives built with no DocC warnings
(`swift package --build-system native generate-documentation --target ReviewUI`, then the same
for `--target SourceLexing`) · an ADR only where the change made a decision that passes the four
gates in ADR-001 — most changes make none.

### Branching

git-flow: `develop` is the default branch, `main` is releases, work happens on
`feature/*` branches that open a pull request into `develop`. `release/x.y.z` merges into
`main` and triggers the tag and GitHub Release.
