# CodeReview — project conventions

A keyboard-driven macOS diff review surface. The **manual** is the DocC catalogue at
[`CodeReviewKit/Sources/ReviewUI/ReviewUI.docc`](CodeReviewKit/Sources/ReviewUI/ReviewUI.docc); it
describes what the app does today for the person using it. The **ADRs** say why it is built this
way, for the person changing it; they live in the maintainer's private notes, not in this repo, written
in German. Read the ADR that covers what you are about to touch before you touch it. This file is
only the how, not the what.

## Layout

```
CodeReviewKit/                  local SPM package — everything except the @main App
  Sources/Models/                domain, the ReviewAdapter port, ReviewRef, routing policy
  Sources/ReviewAdapterLocal/    the working-tree adapter, below libgit2 (+ Git2)
  Sources/ReviewAdapterGitHub/   the pull-request adapter, below GitHub's REST/GraphQL API
  Sources/ReviewAdapterDemo/     the DEBUG-only fixture adapter every preview/snapshot renders
  Sources/ReviewUI/              every @Reducer and its View
    Features/                   one folder per @Reducer, with its View beside it; the view's
                                 building blocks live in <Feature>/Components (one view per
                                 file, each with a demo-fed #Preview) and the values they
                                 render in <Feature>/Content
    Clients/                    AppKit clients no adapter owns (Pasteboard.swift)
    Diffing/                    UI-facing derivations over a diff (intraline, syntax, folds)
    Utils/                      generic mechanism with no domain knowledge — caches, extensions
    PreviewSupport/             the preview catalogue and ThemedPreview
    Theme/                      the one Theme — colours, fonts, shared metrics
    ReviewUI.docc/               the manual
  Sources/SourceLexing/          the syntax lexers, a dependency-free target: text in, [TokenRun] out
  Sources/ReviewMCP/             the MCP server Claude Code talks to — listener, tools, live MCPBridge
  Tests/
    TestSupport/                          shared test-only helpers a plain target can hold —
                                           Testing extensions and Codable conformances aren't
                                           visible cross-module, so this is the one copy of each
    ModelsTests/ ReviewAdapterLocalTests/ ReviewAdapterGitHubTests/ ReviewMCPTests/  one per target above
    ReviewUITests/                        reducer + view-model unit tests (Swift Testing)
    ReviewUISnapshotUITests/              preview snapshots + committed reference images
    SourceLexingTests/                    lexer unit tests (Swift Testing)
App/                      thin shell: @main App, Info.plist, entitlements, assets;
                          the committed .xcodeproj is the source of truth, edited in Xcode
  ci_scripts/             Xcode Cloud hooks — must stay a sibling of the .xcodeproj
```

## Where things are

- [CODING_STANDARDS.md](CODING_STANDARDS.md): the rules a diff is checked against, the shared ones linked from it and this repo's own (import boundaries, the `ReviewAdapter` seam, both modes, keymap, manual, comments, definition of done, branching). Read it before writing code.
- More on how the features work: the maintainer's private project notes, under `references/`. Without them (a cloud session, CI, a fork), go on without it.

## Building the manual

Build the
manual with `swift package --build-system native generate-documentation --target ReviewUI`
from `CodeReviewKit/`, or read it live at <http://localhost:8080/documentation/reviewui> with
`swift package --disable-sandbox --build-system native preview-documentation --target ReviewUI`
— the flag is not optional, and *Build & test* says why. `SourceLexing` sits behind its own seam
(ADR-004), so its four vocabulary symbols left `ReviewUI`'s Topics and are built as a second
archive with `swift package --build-system native generate-documentation --target SourceLexing`.

## Build & test

```sh
git submodule update --init --recursive      # libgit2 lives in CodeReviewKit/Vendor/libgit2
git lfs pull                                 # the snapshot references are LFS objects
swift build                                  # in CodeReviewKit/
swift test --quiet --skip '\.[A-Za-z0-9]+UITests/'   # smoke test
swift test                                   # regression test
swiftlint                                    # ALWAYS from the repo root
xcodebuild build -project App/CodeReview.xcodeproj -scheme CodeReview \
  -destination 'platform=macOS,arch=arm64'
```

**Smoke test** is `swift test --quiet --skip '\.[A-Za-z0-9]+UITests/'` — the same command
`pr.yml` runs — fast and side-effect-free enough to run on every iteration. **Regression test**
is plain `swift test`: every suite, including the ones the smoke test skips, run once before a
PR goes ready for review.

SwiftLint run from a subdirectory has no config in scope and lints the dependency
checkouts instead — hundreds of violations from other people's code.

**A suite that opens a real `NSWindow` names its type `<Name>UITests`, and one that renders
against a reference image `<Name>SnapshotUITests`** — that is the one thing CI's skip depends
on, so a new one is excluded the moment it is named this way, with no edit to `pr.yml`. The
snapshot suffix carries `UITests` on purpose: one skip covers both, and `SnapshotUITests`
still names the snapshot half on its own when only those are wanted. **CI's `swift test`
skips every suite matching that convention** — today `AppWindowUITests`,
`AttributedEditorSeedProofUITests`, `ClipboardLookWindowUITests`, `CodeViewDrawProofUITests`,
`CommentPopoverLoopProofUITests`, `ComponentSnapshotUITests`, `HunkEditorFocusProofUITests`,
`PreviewSnapshotUITests`, `PullRequestSuggestionFocusProofUITests`, `ReviewKeyboardUITests` and
`TokenPromptFocusProofUITests`
— via `--skip '\.[A-Za-z0-9]+UITests/'`, an anchored regex: unanchored, `UITests` would also
match the `ReviewUITests` module name itself and skip that whole target. Run the skipped
suites yourself before switching a PR to ready for review:
`swift test --filter '\.[A-Za-z0-9]+UITests/'` — the same anchored
pattern, since an unanchored `UITests` would filter *in* the whole `ReviewUITests` module too.

The smoke/regression split, and the naming-convention skip beneath it, is a stopgap: Swift
Testing has no declarative way yet to tag a suite for skipping. Swift 6.5 is expected to add
one — once it ships, rebuild both recipes and this convention around tags instead of a
suite-name regex.

**Without `git lfs pull` the snapshot suite fails before it renders anything.** Every
`__Snapshots__` PNG is an LFS object (`.gitattributes`), so an unfetched checkout holds
131-byte pointer files where the images should be. The `.fetchedReferences` trait both snapshot
suites carry scans the directory once and throws, naming the count and the command to run;
without it `SnapshotTesting` loads a pointer as an image, gets `nil`, and force-unwraps — a
`Fatal error` in *its* source that names nothing of this repo, aborting the run before any test
reports. Keep the trait on every new snapshot suite. Both CI paths already do: `ci_post_clone.sh` pulls
them best-effort and `pr.yml` checks out with `lfs: true`, so this is a local-clone trap only.

**A clone without `--recurse-submodules` does not build.** SwiftPM initialises no
submodules, so `CGit2` finds no sources and the error names the directory rather than the
cause. The same line is in `App/ci_scripts/ci_post_clone.sh` and `pr.yml` checks out with
`submodules: recursive`. `CGit2` compiles libgit2 from a manifest this project owns rather
than from CMake — the defines and the exclusion list live in `Package.swift` and are
re-checked on every libgit2 upgrade (ADR-007).

Where `swift` resolves to an older toolchain (through swiftly, say), use `/usr/bin/swift` for these
commands and for building the manual.

**Every DocC command carries `--build-system native`.** SwiftPM's default `swiftbuild` hands DocC's
ExtractAPI every header `CGit2` owns rather than the public ones, and libgit2's private headers do
not stand alone — `deps/zlib/inflate.h` needs `inftrees.h` parsed first, `src/util/hash/win32.h`
wants `wincrypt.h` — so a symbol graph for a C target this project never documents fails the whole
doc build. Exclusions cannot reach it: the headers it trips over belong to files that *are*
compiled. The flag already warns that it is deprecated; when it goes the fix is upstream, not here.

`.demo` separates a UI bug from a git bug in previews and snapshots, and
`WorkingTreeRepositoryTests`/`WorkingTreeIndexTests` assert `.libGit2`'s answer against git's own,
case by case (ADR-007, ADR-011). `ChangedFile.report(of:)` lives in `TestSupport` and
`ChangedFileCodableTests` pins it; change both together.

## Snapshot tests

Every feature ships snapshot tests; a screen with no reference image is not done.

- Add cases to `PreviewCatalog.all`; `#Preview` and the snapshot suite consume the same
  factory, so they cannot drift.
- The suite runs with `record: .missing`: a new case records its reference and **fails
  that run by design**. Look at the recorded PNG, then re-run to verify, then commit it.
- Recorded on Xcode 27 / macOS 27 / Apple silicon — the 26.6-era references match there
  unchanged. A toolchain bump that moves pixels is a deliberate re-record in its own commit.
- **Every pixel has to match, each within a hair** — `precision: 1`, `perceptualPrecision: 0.98`.
  Sub-pixel antialiasing must not fail a run that is visually identical, while a *fraction* of
  pixels differing freely would let a whole column of wrong status letters through.
  `PerceptualImageDiffing.swift` does that comparison rather than the library's own, which hands
  `CIAreaAverage` a `CGRect` where CoreImage on Xcode 27 wants a `CIVector` and aborts the process
  with an uncatchable `NSException` instead of failing the case
  ([#1120](https://github.com/pointfreeco/swift-snapshot-testing/pull/1120)). It goes when that lands.
- Rendering is pinned to **2× and the Generic RGB profile** by the strategy in
  `ScaledImageSnapshotting.swift`, not inherited from whatever window the run happens to
  have. Without that, `swift test` renders at 1× and every case fails against a reference
  Xcode recorded at 2× — the same trap on a headless CI runner. Do not re-record to make
  a scale mismatch go away; it would bake a 1× baseline in.

## App Store screenshots

The Mac store set is captured from the running app, not rendered:

```sh
xcodebuild test -project App/CodeReview.xcodeproj -scheme ScreenshotUITests \
  -destination 'platform=macOS' -skipMacroValidation
```

writes `assets/screenshots/en-US/mac/<case>.png` at 2880×1800, opaque. That folder is ignored:
the set lives in the knowledge base (`Resources/CodeReview/appstore-screenshots`). Each shot is a
`ScreenshotCase` (`ReviewUI/PreviewSupport`, DEBUG only), which names a `PreviewCase`; the app
launched with `-screenshotCase <name>` opens that review on `.demo`, in light appearance, in a
window pinned above every other one. A new shot is a case plus one `testCapture…` that waits for
a text only the finished screen shows.

- **Needs a Retina display and an unlocked screen.** On 1× the window would be 2880×1800 points;
  on a locked screen XCTest times out "enabling automation mode" before any test runs.
- **`TEST SUCCEEDED` alone proves nothing** — compare the files' timestamps with the run's start.

## App Store texts

The store listing (name, subtitle, description, keywords, promotional text) lives in App Store
Connect, not in this repo — read and write it with `asc metadata pull` / `asc apps info edit`
(app ID `6799900907`). **Never name GitHub there**, not in the text and not as a keyword: say
"pull request", "its host's API", "an access token". Every claim has to match the manual.

## Agent skills

### Issue tracker

No GitHub issues (they are disabled). Specs and tickets live in the maintainer's private notes; an agent without access asks the maintainer. See `docs/agents/issue-tracker.md`.

### Domain docs

Single-context: a `GLOSSARY.md` at the repo root, created when first needed, and the ADRs in the maintainer's private notes instead of a `docs/adr/`. See `docs/agents/domain.md`.

## PR evidence
Visual changes: push first, then run `scripts/snapshot-evidence.sh` and paste its output
verbatim under `## Evidence`. Before = base, After = head. Never describe screenshots in prose instead.
Non-visual changes: name the test that went red → green.
