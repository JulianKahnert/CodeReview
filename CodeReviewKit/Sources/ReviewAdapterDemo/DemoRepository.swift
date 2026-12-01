#if DEBUG
import Foundation
import Models

/// These fixtures exist so the UI can be judged on its own: every preview and every
/// snapshot test renders one of them, which makes the awkward cases — a rename, a file
/// moved between folders, a change six folders deep, a binary blob — available on demand
/// instead of having to be staged in a real repository first. When something looks
/// wrong, they separate "the view is wrong" from "git returned something unexpected".
public enum DemoRepository: String, CaseIterable, Sendable {
    /// The baseline from the testing constraint: two changed files, one of them in a
    /// subfolder, and a `LICENSE` that is deliberately absent because it did not change.
    case mixedChanges
    /// Changes spread over a deep tree, including a folder chain that collapses to one row.
    case nestedFolders
    /// A rename, a file moved to another folder, and a copy.
    case movedFiles
    /// The cases that are listed but not rendered as text, plus a deletion.
    case addedDeletedAndBinary
    /// One hunk holding two changes with unchanged lines between them — the shape a partial
    /// stage splits by itself (ADR-009).
    case splitChanges
    /// Content staged and then reverted on disk, beside an ordinary edit the index also holds —
    /// the residue row and a viewed hunk on one screen (issue #86).
    case residueChange
    /// A pull request rather than a working tree: it is opened with a `github.com` URL, so
    /// `isPullRequest` is true and the PR-only affordances are reachable in a preview. It carries
    /// the one file shape only a remote host produces — a patch GitHub withheld.
    case pullRequest
    /// Everything the tokenizer has to say, beside a Markdown file that must stay uncoloured
    /// — including a hunk that opens inside a multiline string, which is the
    /// artifact the dangling-closer pre-scan exists for.
    case swiftSource
    /// Every case the intra-line comparison has to get right on one screen, whitespace-only
    /// changes first.
    case intralineChanges
    /// The three configuration formats, one file each, on one screen — and the Markdown file that
    /// must still render plain, because it is the language deliberately left out.
    case configurationFiles
    /// The TypeScript/JavaScript lexer, dialect and JSX split across four files — with
    /// no deliberately-plain control file, unlike `.swiftSource` and `.configurationFiles`: the
    /// four files already hold the dialect split and the division heuristic against each other.
    case scriptSource
    /// Nothing changed — the state a reviewer lands in most days.
    case clean
    /// The App Store set's working tree: a made-up `pantry` project mid-change.
    case storeWorkingTree
    /// The same change as `pantry`'s pull request, with a discussion on it.
    case storePullRequest

    public var title: String {
        switch self {
        case .mixedChanges: "Mixed changes"
        case .nestedFolders: "Nested folders"
        case .movedFiles: "Moved files"
        case .addedDeletedAndBinary: "Added, deleted and binary"
        case .splitChanges: "Split hunk"
        case .residueChange: "Staged, then reverted"
        case .pullRequest: "Pull request"
        case .swiftSource: "Swift source"
        case .intralineChanges: "Intra-line changes"
        case .configurationFiles: "Configuration files"
        case .scriptSource: "Script source"
        case .clean: "Clean local repository"
        case .storeWorkingTree: "Store local repository"
        case .storePullRequest: "Store pull request"
        }
    }

    /// The address `ref` below turns into a `ReviewRef`: `isPullRequest` derives from that ref's
    /// case, not from this URL (ADR-005) — but the fixture that models a pull request still has
    /// to carry one, since it is what `PullRequestLocator(url:)` parses.
    public var url: URL {
        switch self {
        case .pullRequest: Self.pullRequestURL
        case .storePullRequest: Self.storePullRequestURL
        default: URL(filePath: "/demo/\(rawValue)")
        }
    }

    /// A URL literal has no non-failable initialiser; the fallback is unreachable, and every
    /// PR-mode preview and test would fail loudly on `isPullRequest` if it were not.
    public static let pullRequestURL = URL(string: "https://github.com/JulianKahnert/CodeReview/pull/42")
        ?? URL(filePath: "/demo/pullRequest")

    /// What a review of this fixture is opened with, below the seam (ADR-005). `.demo`'s closures
    /// never resolve the ref, but the `GrantID` still has to be *stable*: two reads of the same
    /// fixture's `.ref` are two reads of the same review, exactly as two opens of the same
    /// repository are — keyed on `rawValue`, which is one case's for as long as the process runs.
    /// The `.workingTree` fallback for a pull request is unreachable for the same reason
    /// `pullRequestURL`'s own fallback is: `isPullRequest` would fail loudly on every PR-mode
    /// preview and test if `pullRequestURL` ever failed to parse.
    public var ref: ReviewRef {
        guard self == .pullRequest || self == .storePullRequest, let locator = PullRequestLocator(url: url) else {
            // Never actually fails — `GrantID.init(rawValue:)` accepts any string — but the
            // fallback keeps this a value rather than a force-unwrap.
            return .workingTree(GrantID(rawValue: "demo:\(rawValue)") ?? GrantID())
        }
        return .pullRequest(locator)
    }

    /// What names this fixture wherever a window needs a label (ADR-005).
    public var displayName: String {
        switch ref {
        case let .pullRequest(locator): locator.label
        case .workingTree: self == .storeWorkingTree ? "pantry" : rawValue
        }
    }

    public var changedFiles: [ChangedFile] {
        switch self {
        case .mixedChanges: Self.mixedChangesFiles
        case .nestedFolders: Self.nestedFolderFiles
        case .movedFiles: Self.movedFileFiles
        case .addedDeletedAndBinary: Self.addedDeletedAndBinaryFiles
        case .splitChanges: Self.splitChangesFiles
        case .residueChange: Self.residueChangeFiles
        case .pullRequest: Self.pullRequestFiles
        case .swiftSource: Self.swiftSourceFiles
        case .configurationFiles: Self.configurationFilesFiles
        case .scriptSource: Self.scriptSourceFiles
        case .intralineChanges: Self.intralineChangesFiles
        case .clean: []
        case .storeWorkingTree: Self.storeWorkingTreeFiles
        case .storePullRequest: Self.storePullRequestFiles
        }
    }

    /// The same fixture with more unchanged code around each change (*Read around a change*). Only
    /// `mixedChanges` models a wider variant; the others hand back the lines they have,
    /// which is also what git does for a file with no more context to give.
    public func changedFiles(at context: DiffContext) -> [ChangedFile] {
        guard self == .mixedChanges else { return changedFiles }
        return context == .default ? Self.mixedChangesFiles : Self.widenedMixedChangesFiles
    }

    /// The comments already on the changes. Only a pull request has any — a working tree has
    /// nowhere to keep them — so every other fixture answers with none.
    public var reviewThreads: [ReviewThread] {
        switch self {
        case .pullRequest: Self.pullRequestThreads
        case .storePullRequest: Self.storePullRequestThreads
        default: []
        }
    }

    /// What the pull request says about itself, for the one fixture that is one. Deliberately a
    /// mixed answer: approved, CI failing and a merge the host is blocking puts all three of the
    /// card's colours on one screen.
    public var facts: PullRequestFacts? {
        switch self {
        case .pullRequest: Self.pullRequestFacts
        case .storePullRequest: Self.storePullRequestFacts
        default: nil
        }
    }
}

extension DemoRepository {
    /// What the reviewer has already judged — or what `git add -p` did before the review opened,
    /// which is the same thing (ADR-009). A case names how much of which file is in the index and
    /// the fixture is handed over carrying it.
    public enum Marks: String, Hashable, Sendable {
        case none
        /// One file finished and one hunk of the next: the tree indicator, a checked and an
        /// unchecked checkbox side by side, and a part-way count, in one screen.
        case midReview
        /// The file a review opens on is finished, so the diff pane renders collapsed.
        case firstFileViewed
        /// The seam `git add -p`'s `s` leaves: the split fixture's first run staged, the
        /// second not — the state a split derives from with no key pressed (ADR-009).
        case splitSeam
        /// One line of a run staged and the rest of it not: what a single `Space` in the line
        /// layer leaves behind, and the state hunk-mode has to show without being asked
        /// (ADR-009).
        case midRunLine
        /// The same one atom finer: the first run staged whole, one line of the second staged —
        /// a seam with a sub-hunk in progress beside it, which is where the per-atom rule shows
        /// (ADR-009).
        case seamAndMidRunLine
        /// Every file finished: the end of a review, and the one row the filter is left with.
        case allViewed
    }
}

extension DemoRepository.Marks {
    public var suffix: String {
        switch self {
        case .none: ""
        case .midReview: "-marked"
        case .firstFileViewed: "-collapsed"
        case .splitSeam: "-seam"
        case .midRunLine: "-midrun"
        case .seamAndMidRunLine: "-seam-midrun"
        case .allViewed: "-allviewed"
        }
    }

    public var description: String {
        switch self {
        case .none: ""
        case .midReview: " · mid-review"
        case .firstFileViewed: " · first file viewed"
        case .splitSeam: " · seam"
        case .midRunLine: " · line staged"
        case .seamAndMidRunLine: " · seam · line staged"
        case .allViewed: " · all viewed"
        }
    }

    /// How much of each named file the fixture has viewed; `nil` means all of it. The names are
    /// the demo repository's own paths, so a fixture that outlives its file fails loudly in the
    /// snapshot rather than silently marking nothing.
    private var viewed: [(path: String, hunks: Int?)] {
        switch self {
        case .none, .splitSeam, .midRunLine, .seamAndMidRunLine, .allViewed: []

        // `README.md` completely, and one of the two hunks of the file the review opens on —
        // `docs/user-stories.md`, because folders sort ahead of root files in the tree.
        case .midReview: [("README.md", nil), ("docs/user-stories.md", 1)]

        case .firstFileViewed: [("docs/user-stories.md", nil)]
        }
    }

    /// The demo files as the index would already hold them — the same values the stream
    /// delivers, so a preview renders what a real repository in that state would (ADR-009).
    public func applied(to files: [ChangedFile]) -> [ChangedFile] {
        if self == .midRunLine {
            // One line of a *multi-line* run, so the run stays unviewed and the hunk reads in
            // progress: `docs/user-stories.md` is the file a review of this fixture opens on, and
            // its second hunk is the one whose run holds more than one change line. Named rather
            // than searched for, so a fixture that reshapes fails the tests that read this state.
            return files.map { file in
                guard file.path == "docs/user-stories.md", file.hunks.count > 1,
                      let line = file.hunks[1].changeLineIDs.dropFirst().first else { return file }
                var marked = file
                marked.setViewed(true, ofLines: [line], inHunk: file.hunks[1].id)
                return marked
            }
        }
        if self == .seamAndMidRunLine {
            return files.map { file in
                guard let hunk = file.hunks.first, hunk.changeRuns.count > 1,
                      let line = hunk.changeLineIDs(in: hunk.changeRuns[1]).first else { return file }
                var marked = file
                marked.setViewed(true, ofRun: 0, inHunk: hunk.id)
                marked.setViewed(true, ofLines: [line], inHunk: hunk.id)
                return marked
            }
        }
        if self == .allViewed {
            return files.map { file in
                var marked = file
                guard !file.hunks.isEmpty else {
                    marked.isViewed = true
                    return marked
                }
                for hunk in file.hunks {
                    marked.setViewed(true, ofHunk: hunk.id)
                }
                return marked
            }
        }
        if self == .splitSeam {
            // Run-sized: the first run of every hunkful file's first hunk, which for the
            // split fixture is exactly the state `git add -p`'s `s` leaves behind (ADR-009).
            return files.map { file in
                var marked = file
                marked.setViewed(true, ofRun: 0, inHunk: 0)
                return marked
            }
        }
        let viewed = self.viewed
        guard !viewed.isEmpty else { return files }
        return files.map { file in
            guard let entry = viewed.first(where: { $0.path == file.path }) else { return file }
            var marked = file
            guard !file.hunks.isEmpty else {
                // A binary blob or an edit-less rename has no hunks at all: whole-entry equality
                // is the entire mark (ADR-009).
                marked.isViewed = true
                return marked
            }
            for hunk in file.hunks.prefix(entry.hunks ?? file.hunks.count) {
                marked.setViewed(true, ofHunk: hunk.id)
            }
            return marked
        }
    }
}

// MARK: - Fixtures

extension DemoRepository {
    /// Two runs cut by three unchanged lines: `-U3` glues them into one hunk, exactly the
    /// shape a run-sized mark exists for (ADR-009).
    private static let splitChangesFiles: [ChangedFile] = [
        ChangedFile(
            path: "Sources/Diff/HunkParser.swift",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 8,
                    oldCount: 11,
                    newStart: 8,
                    newCount: 11,
                    heading: "func parse(_ line: Substring)",
                    lines: [
                        .context(0, old: 8, new: 8, "    guard !line.isEmpty else {"),
                        .context(1, old: 9, new: 9, "        return nil"),
                        .context(2, old: 10, new: 10, "    }"),
                        .removal(3, old: 11, "    let marker = line.first"),
                        .addition(4, new: 11, "    let marker = line.utf8.first"),
                        .context(5, old: 12, new: 12, "    switch marker {"),
                        .context(6, old: 13, new: 13, "    case nil:"),
                        .context(7, old: 14, new: 14, "        return nil"),
                        .removal(8, old: 15, "    case \"+\":"),
                        .addition(9, new: 15, "    case UInt8(ascii: \"+\"):"),
                        .context(10, old: 16, new: 16, "        return .addition"),
                        .context(11, old: 17, new: 17, "    default:"),
                        .context(12, old: 18, new: 18, "        return nil")
                    ]
                )
            ])
        )
    ]

    /// A file staged and reverted, whose review shows both an in-progress hunk, poisoned by the
    /// residue past it, and the residue no display hunk reaches on its own (issue #86).
    private static let residueChangeFiles: [ChangedFile] = [
        ChangedFile(
            path: "Sources/App/FeatureFlags.swift",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 3,
                    newStart: 1,
                    newCount: 3,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "enum FeatureFlags {"),
                        .removal(1, old: 2, "    static let newOnboarding = false"),
                        .addition(2, new: 2, "    static let newOnboarding = true"),
                        .context(3, old: 3, new: 3, "}")
                    ],
                    // The residue past it explains nothing of this hunk, so it poisons the
                    // mark even though every one of these lines matches the index (ADR-009).
                    viewedLines: [1, 2],
                    hasIndexResidue: true
                ),
                // `git add debugMenu = true` then reverted on disk: the index still holds it, and
                // this is the one row that says so (ADR-009).
                DiffHunk(
                    id: 1,
                    oldStart: 6,
                    oldCount: 1,
                    newStart: 3,
                    newCount: 0,
                    heading: "",
                    lines: [.removal(0, old: 6, "    static let debugMenu = true")],
                    isIndexResidue: true
                )
            ])
        )
    ]

    // LICENSE is intentionally not in this list: it exists in the repository and has
    // no changes, so the file tree must not show it.
    private static let mixedChangesFiles: [ChangedFile] = [
        ChangedFile(
            path: "README.md",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 6,
                    newStart: 1,
                    newCount: 7,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "# CodeReview"),
                        .context(1, old: 2, new: 2, ""),
                        .removal(2, old: 3, "A macOS app for reading diffs."),
                        .addition(3, new: 3, "A macOS app for **code review**: reading a diff fast,"),
                        .addition(4, new: 4, "without touching the mouse."),
                        .context(5, old: 4, new: 5, ""),
                        .context(6, old: 5, new: 6, "## Why"),
                        .context(7, old: 6, new: 7, "")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "docs/user-stories.md",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 12,
                    oldCount: 5,
                    newStart: 12,
                    newCount: 6,
                    heading: "## Vision & scope",
                    lines: [
                        .context(0, old: 12, new: 12, "- **Target user:** A Swift developer doing several"),
                        .context(1, old: 13, new: 13, "  code reviews a day, keyboard-driven."),
                        .addition(2, new: 14, "  <!-- TODO(review): name the marked state before US-7 -->"),
                        .context(3, old: 14, new: 15, "- **Core job:** Walk an unfamiliar diff fast."),
                        .context(4, old: 15, new: 16, ""),
                        .context(5, old: 16, new: 17, "## Constraints")
                    ]
                ),
                DiffHunk(
                    id: 1,
                    oldStart: 88,
                    oldCount: 4,
                    newStart: 89,
                    newCount: 6,
                    heading: "### Epic A — Open and see the diff",
                    lines: [
                        .context(0, old: 88, new: 89, "  - Given a git repository with uncommitted changes"),
                        .removal(1, old: 89, "  - [ ] Renames are shown as renames"),
                        .addition(2, new: 90, "  - [ ] Renames are shown as renames; binary files are"),
                        .addition(3, new: 91, "        listed but not rendered as text"),
                        .context(4, old: 90, new: 92, "  - [ ] Behaviour on a clean working tree is undefined"),
                        .context(5, old: 91, new: 93, "")
                    ]
                )
            ])
        )
    ]

    /// `mixedChangesFiles` as `git diff -U10` would show it: the same changes, the same
    /// line numbers, more unchanged code around them.
    private static let widenedMixedChangesFiles: [ChangedFile] = [
        ChangedFile(
            path: "README.md",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 12,
                    newStart: 1,
                    newCount: 13,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "# CodeReview"),
                        .context(1, old: 2, new: 2, ""),
                        .removal(2, old: 3, "A macOS app for reading diffs."),
                        .addition(3, new: 3, "A macOS app for **code review**: reading a diff fast,"),
                        .addition(4, new: 4, "without touching the mouse."),
                        .context(5, old: 4, new: 5, ""),
                        .context(6, old: 5, new: 6, "## Why"),
                        .context(7, old: 6, new: 7, ""),
                        .context(8, old: 7, new: 8, "GitHub's PR view has no real keyboard navigation, and"),
                        .context(9, old: 8, new: 9, "locally there is no review surface at all."),
                        .context(10, old: 9, new: 10, ""),
                        .context(11, old: 10, new: 11, "## Status"),
                        .context(12, old: 11, new: 12, ""),
                        .context(13, old: 12, new: 13, "Work in progress — see docs/user-stories.md.")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "docs/user-stories.md",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 5,
                    oldCount: 18,
                    newStart: 5,
                    newCount: 19,
                    heading: "# User Stories — CodeReviewApp",
                    lines: [
                        .context(0, old: 5, new: 5, "## Vision & scope"),
                        .context(1, old: 6, new: 6, ""),
                        .context(2, old: 7, new: 7, "- **Problem:** High-volume code review, mostly of code"),
                        .context(3, old: 8, new: 8, "  the reviewer did not write himself."),
                        .context(4, old: 9, new: 9, ""),
                        .context(5, old: 10, new: 10, "- **Success signal:** A review done without the mouse."),
                        .context(6, old: 11, new: 11, ""),
                        .context(7, old: 12, new: 12, "- **Target user:** A Swift developer doing several"),
                        .context(8, old: 13, new: 13, "  code reviews a day, keyboard-driven."),
                        .addition(9, new: 14, "  <!-- TODO(review): name the marked state before US-7 -->"),
                        .context(10, old: 14, new: 15, "- **Core job:** Walk an unfamiliar diff fast."),
                        .context(11, old: 15, new: 16, ""),
                        .context(12, old: 16, new: 17, "## Constraints"),
                        .context(13, old: 17, new: 18, ""),
                        .context(14, old: 18, new: 19, "- **Platforms:** macOS only. Explicitly no iOS."),
                        .context(15, old: 19, new: 20, "- **Persistence:** local only, in plain files."),
                        .context(16, old: 20, new: 21, "- **Offline:** total. Zero outbound connections in v1."),
                        .context(17, old: 21, new: 22, "- **Privacy:** reads and writes inside the repo only."),
                        .context(18, old: 22, new: 23, "")
                    ]
                ),
                DiffHunk(
                    id: 1,
                    oldStart: 80,
                    oldCount: 17,
                    newStart: 81,
                    newCount: 18,
                    heading: "## MVP — user stories",
                    lines: [
                        .context(0, old: 80, new: 81, "### Epic A — Open and see the diff"),
                        .context(1, old: 81, new: 82, ""),
                        .context(2, old: 82, new: 83, "#### US-1 · Open a repository and see its changes"),
                        .context(3, old: 83, new: 84, ""),
                        .context(4, old: 84, new: 85, "- **As a** reviewer **I want** to point the app at a"),
                        .context(5, old: 85, new: 86, "  local repository and see its uncommitted changes."),
                        .context(6, old: 86, new: 87, "- **Acceptance:**"),
                        .context(7, old: 87, new: 88, ""),
                        .context(8, old: 88, new: 89, "  - Given a git repository with uncommitted changes"),
                        .removal(9, old: 89, "  - [ ] Renames are shown as renames"),
                        .addition(10, new: 90, "  - [ ] Renames are shown as renames; binary files are"),
                        .addition(11, new: 91, "        listed but not rendered as text"),
                        .context(12, old: 90, new: 92, "  - [ ] Behaviour on a clean working tree is undefined"),
                        .context(13, old: 91, new: 93, ""),
                        .context(14, old: 92, new: 94, "#### US-1.1 · First-use refinements of the review surface"),
                        .context(15, old: 93, new: 95, ""),
                        .context(16, old: 94, new: 96, "- **As a** reviewer who just used US-1 **I want** the"),
                        .context(17, old: 95, new: 97, "  rough edges fixed and the surface split up."),
                        .context(18, old: 96, new: 98, "")
                    ]
                )
            ])
        )
    ]

    private static let nestedFolderFiles: [ChangedFile] = [
        ChangedFile(
            path: "Package.swift",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 13,
                    oldCount: 3,
                    newStart: 13,
                    newCount: 3,
                    heading: "let package = Package(",
                    lines: [
                        .context(0, old: 13, new: 13, "    platforms: ["),
                        .removal(1, old: 14, "        .macOS(.v15)"),
                        .addition(2, new: 14, "        .macOS(.v26)"),
                        .context(3, old: 15, new: 15, "    ],")
                    ]
                )
            ])
        ),
        // A folder chain with a single child at every level — the whole chain has to
        // collapse into one row.
        ChangedFile(
            path: "Sources/CodeReviewKit/Features/Review/ReviewFeature.swift",
            change: .added,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 0,
                    oldCount: 0,
                    newStart: 1,
                    newCount: 4,
                    heading: "",
                    lines: [
                        .addition(0, new: 1, "import ComposableArchitecture"),
                        .addition(1, new: 2, ""),
                        .addition(2, new: 3, "@Reducer"),
                        .addition(3, new: 4, "public struct ReviewFeature {}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "Sources/CodeReviewKit/Models/FileTree.swift",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 4,
                    oldCount: 3,
                    newStart: 4,
                    newCount: 4,
                    heading: "public struct FileTree {",
                    lines: [
                        .context(0, old: 4, new: 4, "    public let nodes: [Node]"),
                        .addition(1, new: 5, ""),
                        .addition(2, new: 6, "    public static let empty = FileTree(nodes: [])"),
                        .context(3, old: 5, new: 7, "}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "Tests/CodeReviewKitTests/FileTreeTests.swift",
            change: .added,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 0,
                    oldCount: 0,
                    newStart: 1,
                    newCount: 3,
                    heading: "",
                    lines: [
                        .addition(0, new: 1, "import Testing"),
                        .addition(1, new: 2, ""),
                        .addition(2, new: 3, "@Suite struct FileTreeTests {}")
                    ]
                )
            ])
        )
    ]

    private static let movedFileFiles: [ChangedFile] = [
        ChangedFile(
            path: "Sources/CodeReviewKit/Clients/RepositoryClient.swift",
            change: .renamed(from: "Sources/CodeReviewKit/Clients/DiffProvider.swift"),
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 4,
                    newStart: 1,
                    newCount: 4,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "@DependencyClient"),
                        .removal(1, old: 2, "public struct DiffProvider: Sendable {"),
                        .addition(2, new: 2, "public struct RepositoryClient: Sendable {"),
                        .context(3, old: 3, new: 3, "    public var changedFiles: @Sendable (URL) async throws -> [ChangedFile]"),
                        .context(4, old: 4, new: 4, "}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "docs/decisions/0001-repository-client.md",
            change: .renamed(from: "notes/repository-client.md"),
            diff: .text([])
        ),
        ChangedFile(
            path: "Sources/CodeReviewKit/Clients/RepositoryClient+Demo.swift",
            change: .copied(from: "Sources/CodeReviewKit/Clients/RepositoryClient+LocalGit.swift"),
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 2,
                    newStart: 1,
                    newCount: 2,
                    heading: "",
                    lines: [
                        .removal(0, old: 1, "extension RepositoryClient {"),
                        .removal(1, old: 2, "    public static let localGit = Self("),
                        .addition(2, new: 1, "extension RepositoryClient {"),
                        .addition(3, new: 2, "    public static func demo(_ repository: DemoRepository) -> Self {")
                    ]
                )
            ])
        )
    ]

    private static let addedDeletedAndBinaryFiles: [ChangedFile] = [
        ChangedFile(
            path: "App/CodeReview/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png",
            change: .added,
            diff: .binary
        ),
        ChangedFile(
            path: "CHANGELOG.md",
            change: .added,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 0,
                    oldCount: 0,
                    newStart: 1,
                    newCount: 4,
                    heading: "",
                    lines: [
                        .addition(0, new: 1, "# Changelog"),
                        .addition(1, new: 2, ""),
                        .addition(2, new: 3, "## Unreleased"),
                        .addition(3, new: 4, "- Open a repository and see its uncommitted changes."),
                        .noNewline(4)
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "Sources/CodeReviewKit/Legacy/DiffScanner.swift",
            change: .deleted,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 5,
                    newStart: 0,
                    newCount: 0,
                    heading: "",
                    lines: [
                        .removal(0, old: 1, "import Foundation"),
                        .removal(1, old: 2, ""),
                        .removal(2, old: 3, "struct DiffScanner {"),
                        .removal(3, old: 4, "    func scan() -> [String] { [] }"),
                        .removal(4, old: 5, "}")
                    ]
                )
            ])
        )
    ]

    /// A pull request's own shapes: a file whose patch the host withheld — binary or oversized,
    /// and the API does not say which — beside ordinary text changes, so the placeholder and the
    /// diff are on one screen. It opens on the withheld file, because folders sort ahead
    /// of root files and `App/` sorts first.
    private static let pullRequestFiles: [ChangedFile] = [
        ChangedFile(
            path: "App/Resources/onboarding.pdf",
            change: .added,
            diff: .unavailable
        ),
        ChangedFile(
            path: "Sources/CodeReviewKit/Clients/GitHubAPI.swift",
            change: .added,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 0,
                    oldCount: 0,
                    newStart: 1,
                    newCount: 6,
                    heading: "",
                    lines: [
                        .addition(0, new: 1, "import Foundation"),
                        .addition(1, new: 2, ""),
                        .addition(2, new: 3, "struct GitHubAPI: Sendable {"),
                        .addition(3, new: 4, "    let token: String"),
                        .addition(4, new: 5, "    let locator: PullRequestLocator"),
                        .addition(5, new: 6, "}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "README.md",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 24,
                    oldCount: 4,
                    newStart: 24,
                    newCount: 5,
                    heading: "## Reviewing a pull request",
                    lines: [
                        .context(0, old: 24, new: 24, "Point the app at a pull request:"),
                        .context(1, old: 25, new: 25, ""),
                        .removal(2, old: 26, "    codereview --pr 40"),
                        .addition(3, new: 26, "    codereview --pr https://github.com/owner/name/pull/40"),
                        .addition(4, new: 27, "    codereview --pr 40 --repo owner/name"),
                        .context(5, old: 27, new: 28, "")
                    ]
                )
            ])
        )
    ]

    /// The card's own fixture, deliberately mixed: approved, CI failing and a merge the host is
    /// blocking puts all three of its colours on one screen (issue #80).
    private static let pullRequestFacts = PullRequestFacts(
        title: "Read the GitHub seam through one transport",
        body: """
        Every call to the host goes through **one** closure now, so a test can script the whole seam without a network.

        - `GitHubAPI` holds the token and never logs it
        - the poll carries its own `ETag`
        - a refused mutation is a failure, `200` or not
        """,
        author: "octocat",
        baseBranch: "develop",
        headBranch: "one-transport",
        state: .open,
        autoMerge: PullRequestFacts.AutoMerge(method: .squash),
        hasConflicts: false,
        signals: PullRequestFacts.Signals(reviewDecision: .approved, mergeState: .blocked, checks: .failing),
        // Chosen to exercise the brightness clamp in both appearances: `fef2c0` is near-white, so
        // the light band has something to pull down, and `0b1e3d` is near-black, lifted by the dark one.
        labels: [
            PullRequestFacts.Label(name: "bug", color: "d73a4a"),
            PullRequestFacts.Label(name: "seam", color: "fef2c0"),
            PullRequestFacts.Label(name: "needs-tests", color: "0b1e3d")
        ]
    )

    /// Every shape the comment surface has to draw, once each: a published thread with a reply and
    /// an unsent answer under it — the mixed thread the marker colour is about — the
    /// reviewer's own unpublished draft, a resolved *and* outdated thread on the removed side — which
    /// is counted and listed but has no row to mark — an outdated one that is not resolved, which is
    /// the only place the **Outdated** chip renders, and a file-level thread on the file whose patch
    /// the host withheld.
    ///
    /// The timestamps are ages, and each is an exact multiple of the unit it renders in: a relative
    /// time counts calendar boundaries, so 25 hours ago reads "1 day ago" at noon and "2 days ago"
    /// just after midnight — and a reference image can only hold one of them.
    private static let pullRequestThreads: [ReviewThread] = [
        ReviewThread(
            id: "PRRT_published",
            path: "Sources/CodeReviewKit/Clients/GitHubAPI.swift",
            anchor: .line(4, side: .new),
            comments: [
                ReviewThread.Comment(
                    id: "PRRC_1",
                    author: "octocat",
                    body: "Hold the token in the Keychain rather than on the struct.",
                    createdAt: Date(timeIntervalSinceNow: -2 * 3_600)
                ),
                ReviewThread.Comment(
                    id: "PRRC_2",
                    author: "JulianKahnert",
                    body: "It is read from the store per call; this is only the resolved value.",
                    createdAt: Date(timeIntervalSinceNow: -3_600),
                    isMine: true
                ),
                ReviewThread.Comment(
                    id: "PRRC_7",
                    author: "JulianKahnert",
                    body: "Renaming it `resolvedToken` would say that at the call site.",
                    createdAt: Date(timeIntervalSinceNow: -10 * 60),
                    isDraft: true,
                    isMine: true
                )
            ]
        ),
        ReviewThread(
            id: "PRRT_draft",
            path: "Sources/CodeReviewKit/Clients/GitHubAPI.swift",
            anchor: .line(6, side: .new),
            comments: [
                ReviewThread.Comment(
                    id: "PRRC_3",
                    author: "JulianKahnert",
                    body: "Worth a doc comment saying which endpoints this covers.",
                    createdAt: Date(timeIntervalSinceNow: -25 * 60),
                    isDraft: true,
                    isMine: true
                )
            ]
        ),
        ReviewThread(
            id: "PRRT_settled",
            path: "README.md",
            anchor: .line(26, side: .old),
            isResolved: true,
            isOutdated: true,
            comments: [
                ReviewThread.Comment(
                    id: "PRRC_4",
                    author: "octocat",
                    body: "The short form is worth keeping in the README too.",
                    createdAt: Date(timeIntervalSinceNow: -3 * 86_400)
                )
            ]
        ),
        ReviewThread(
            id: "PRRT_outdated",
            path: "README.md",
            anchor: .line(4, side: .new),
            isOutdated: true,
            comments: [
                ReviewThread.Comment(
                    id: "PRRC_6",
                    author: "octocat",
                    body: "This sentence moved while the review was open.",
                    createdAt: Date(timeIntervalSinceNow: -6 * 3_600)
                )
            ]
        ),
        ReviewThread(
            id: "PRRT_file",
            path: "App/Resources/onboarding.pdf",
            anchor: .file,
            comments: [
                ReviewThread.Comment(
                    id: "PRRC_5",
                    author: "octocat",
                    body: "Can this ship as an asset catalogue entry instead?",
                    createdAt: Date(timeIntervalSinceNow: -86_400)
                )
            ]
        )
    ]

    /// The three configuration lexers on one screen. The paths are the ones this
    /// repository and its siblings actually contain, so the fixture doubles as a check that
    /// `SourceLanguage(path:)` recognises a workflow file and a `ci_scripts` shell script — and the
    /// Markdown file is the control, carrying `true`, a number and a `#` that must all render plain.
    private static let configurationFilesFiles: [ChangedFile] = [
        ChangedFile(
            path: ".github/workflows/pr.yml",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 9,
                    newStart: 1,
                    newCount: 10,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "name: pr"),
                        .context(1, old: 2, new: 2, ""),
                        .context(2, old: 3, new: 3, "on:"),
                        .context(3, old: 4, new: 4, "  pull_request:"),
                        .removal(4, old: 5, "    branches: [main]"),
                        .addition(5, new: 5, "    branches: [develop, main]  # both, since git-flow"),
                        .context(6, old: 6, new: 6, ""),
                        .context(7, old: 7, new: 7, "jobs:"),
                        .context(8, old: 8, new: 8, "  test:"),
                        .removal(9, old: 9, "    timeout-minutes: 20"),
                        .addition(10, new: 9, "    timeout-minutes: 30"),
                        .addition(11, new: 10, "    continue-on-error: false")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "App/ci_scripts/ci_post_clone.sh",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 7,
                    newStart: 1,
                    newCount: 8,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "#!/bin/sh"),
                        .context(1, old: 2, new: 2, "set -euo pipefail"),
                        .context(2, old: 3, new: 3, ""),
                        .removal(3, old: 4, "cd \"$CI_PRIMARY_REPOSITORY_PATH\""),
                        .addition(4, new: 4, "cd \"${CI_PRIMARY_REPOSITORY_PATH:?no checkout}\""),
                        .context(5, old: 5, new: 5, ""),
                        .context(6, old: 6, new: 6, "# libgit2 lives in a submodule; a clone without it does not build."),
                        .removal(7, old: 7, "git submodule update --init"),
                        .addition(8, new: 7, "if ! git submodule update --init --recursive; then"),
                        .addition(9, new: 8, "  echo 'submodules failed' >&2 && exit 1")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "package.json",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 6,
                    newStart: 1,
                    newCount: 7,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "{"),
                        .context(1, old: 2, new: 2, "  \"name\": \"codereview-docs\","),
                        .removal(2, old: 3, "  \"version\": \"0.9.0\","),
                        .addition(3, new: 3, "  \"version\": \"1.0.0\","),
                        .removal(4, old: 4, "  \"private\": false,"),
                        .addition(5, new: 4, "  \"private\": true,"),
                        .addition(6, new: 5, "  \"retries\": 3,"),
                        .context(7, old: 5, new: 6, "  \"license\": null"),
                        .context(8, old: 6, new: 7, "}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "README.md",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 3,
                    newStart: 1,
                    newCount: 3,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "# CodeReview"),
                        .removal(1, old: 2, "Set `retries: 3` in the workflow. # not a comment here"),
                        .addition(2, new: 2, "Set `retries: 30` in the workflow. # still not a comment"),
                        .context(3, old: 3, new: 3, "")
                    ]
                )
            ])
        )
    ]

    /// The tokenizer's fixture. The Swift file sorts first — folders sort ahead of
    /// root files — so the review opens on it, and the Markdown file beside it is the control: it
    /// carries `let`, a number and a `//` on purpose, and must render every one of them plain.
    private static let swiftSourceFiles: [ChangedFile] = [
        ChangedFile(
            path: "Sources/CodeReviewKit/Models/Greeting.swift",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 8,
                    newStart: 1,
                    newCount: 9,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "import Foundation"),
                        .context(1, old: 2, new: 2, ""),
                        .removal(2, old: 3, "/// A greeting."),
                        .addition(3, new: 3, "/* A greeting, and every kind the palette has to say"),
                        .addition(4, new: 4, "   something about: a type, a call, a number. */"),
                        .context(5, old: 4, new: 5, "@MainActor"),
                        .context(6, old: 5, new: 6, "public struct Greeting: Sendable {"),
                        .removal(7, old: 6, "    public let count = 3"),
                        .addition(8, new: 7, "    public let count = 0x1F"),
                        .context(9, old: 7, new: 8, "    public func render() -> String { Self.banner }"),
                        .context(10, old: 8, new: 9, "}")
                    ]
                ),
                // Opens *inside* the multiline string `banner` — the closing `"""` is the only
                // evidence of it, which is exactly what the pre-scan reads.
                DiffHunk(
                    id: 1,
                    oldStart: 18,
                    oldCount: 8,
                    newStart: 19,
                    newCount: 8,
                    heading: "extension Greeting {",
                    lines: [
                        .context(0, old: 18, new: 19, "        Welcome to the review."),
                        .removal(1, old: 19, "        Press j and k to walk the hunks."),
                        .addition(2, new: 20, "        Press j and k to walk hunks, i to edit."),
                        .context(3, old: 20, new: 21, "        \"\"\""),
                        .context(4, old: 21, new: 22, ""),
                        .context(5, old: 22, new: 23, "    static func check() {"),
                        .removal(6, old: 23, "        #expect(banner.isEmpty == false)"),
                        .addition(7, new: 24, "        #expect(!banner.isEmpty, \"the banner is not empty\")"),
                        .context(8, old: 24, new: 25, "    }"),
                        .context(9, old: 25, new: 26, "}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "README.md",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 3,
                    oldCount: 5,
                    newStart: 3,
                    newCount: 5,
                    heading: "",
                    lines: [
                        .context(0, old: 3, new: 3, "## Reviewing"),
                        .context(1, old: 4, new: 4, ""),
                        .removal(2, old: 5, "Press `j` to walk the hunks. Here `let count = 3` is prose."),
                        .addition(3, new: 5, "Press `j` to walk hunks, `i` to edit. `let count = 0x1F` // still prose."),
                        .context(4, old: 6, new: 6, ""),
                        .context(5, old: 7, new: 7, "See docs/user-stories.md for the rest.")
                    ]
                )
            ])
        )
    ]

    /// The TypeScript/JavaScript lexer's fixture. `src/api/…` sorts first, so the
    /// review opens on the TypeScript file.
    private static let scriptSourceFiles: [ChangedFile] = [
        ChangedFile(
            path: "src/api/client.ts",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 10,
                    newStart: 1,
                    newCount: 18,
                    heading: "",
                    lines: [
                        .addition(0, new: 1, "interface ClientConfig {"),
                        .addition(1, new: 2, "    baseURL: string"),
                        .addition(2, new: 3, "    retries?: number"),
                        .addition(3, new: 4, "}"),
                        .addition(4, new: 5, ""),
                        .addition(5, new: 6, "type FetchResult<T> = { data: T; cached: boolean }"),
                        .addition(6, new: 7, ""),
                        .addition(7, new: 8, "@LogCalls()"),
                        .context(8, old: 1, new: 9, "export class ApiClient {"),
                        .removal(9, old: 2, "    constructor(private config) {}"),
                        .addition(10, new: 10, "    constructor(private config: ClientConfig) {}"),
                        .context(11, old: 3, new: 11, ""),
                        .removal(12, old: 4, "    fetch(path) {"),
                        .addition(13, new: 12, "    async fetch<T>(path: string): Promise<FetchResult<T>> {"),
                        .removal(14, old: 5, "        const url = this.config.baseURL + '/' + path"),
                        .addition(15, new: 13, "        const url = `${this.config.baseURL}/${path}`"),
                        .removal(16, old: 6, "        const clean = path.replace('^/+', '')"),
                        .addition(17, new: 14, "        const clean = path.replace(/^\\/+/, '')"),
                        .removal(18, old: 7, "        const response = fetch(url)"),
                        .addition(19, new: 15, "        const response = await fetch(url)"),
                        .removal(20, old: 8, "        return response.json()"),
                        .addition(21, new: 16, "        return { data: await response.json(), cached: false }"),
                        .context(22, old: 9, new: 17, "    }"),
                        .context(23, old: 10, new: 18, "}")
                    ]
                ),
                // Opens right after a dangling `*/` — the doc comment above it is outside the
                // window, so its closer is the only evidence `entryState` has to seed from.
                DiffHunk(
                    id: 1,
                    oldStart: 42,
                    oldCount: 10,
                    newStart: 46,
                    newCount: 10,
                    heading: "export function parseHeaders(raw: string) {",
                    lines: [
                        .context(0, old: 42, new: 46, "     */"),
                        .context(1, old: 43, new: 47, "export function parseHeaders(raw: string): Record<string, string> {"),
                        .removal(2, old: 44, "    const lines = raw.split('\\n')"),
                        .addition(3, new: 48, "    const lines = raw.split(/\\r?\\n/)"),
                        .context(4, old: 45, new: 49, "    const headers: Record<string, string> = {}"),
                        .context(5, old: 46, new: 50, "    for (const line of lines) {"),
                        .removal(6, old: 47, "        const [key, value] = line.split(':')"),
                        .addition(7, new: 51, "        const [key, value] = line.split(/:\\s*/)"),
                        .context(8, old: 48, new: 52, "        if (key) headers[key.trim()] = value?.trim() ?? ''"),
                        .context(9, old: 49, new: 53, "    }"),
                        .context(10, old: 50, new: 54, "    return headers"),
                        .context(11, old: 51, new: 55, "}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "src/components/Panel.tsx",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 3,
                    newStart: 1,
                    newCount: 5,
                    heading: "",
                    lines: [
                        .addition(0, new: 1, "import { Panel } from './Panel'"),
                        .addition(1, new: 2, ""),
                        .context(2, old: 1, new: 3, "export function EmptyState() {"),
                        .removal(3, old: 2, "    return <div className=\"wide\">nothing to review yet</div>"),
                        .addition(4, new: 4, "    return <Panel className=\"wide\">nothing to review yet</Panel>"),
                        .context(5, old: 3, new: 5, "}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "src/legacy/format.js",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 1,
                    oldCount: 5,
                    newStart: 1,
                    newCount: 6,
                    heading: "",
                    lines: [
                        .context(0, old: 1, new: 1, "function formatSummary(counts, type, interface) {"),
                        .context(1, old: 2, new: 2, "    const total = counts.total"),
                        .context(2, old: 3, new: 3, "    const count = counts.reviewed"),
                        .addition(3, new: 4, "    const average = total / count / 2"),
                        .removal(4, old: 4, "    return `${type} via ${interface}: ${total} of ${count}`"),
                        .addition(5, new: 5, "    return `${type} via ${interface}: ${average.toFixed(1)} avg`"),
                        .context(6, old: 5, new: 6, "}")
                    ]
                )
            ])
        ),
        ChangedFile(
            path: "src/legacy/Panel.jsx",
            change: .added,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 0,
                    oldCount: 0,
                    newStart: 1,
                    newCount: 5,
                    heading: "",
                    lines: [
                        .addition(0, new: 1, "import { Panel } from './Panel'"),
                        .addition(1, new: 2, ""),
                        .addition(2, new: 3, "export function EmptyState() {"),
                        .addition(3, new: 4, "    return <Panel className=\"wide\">nothing to review yet</Panel>"),
                        .addition(4, new: 5, "}")
                    ]
                )
            ])
        )
    ]
}

extension DemoRepository {
    /// Every rule of the intra-line comparison on one screen, in the order a
    /// reviewer meets them: one word swapped, an indent that changed and nothing else, trailing
    /// whitespace that is otherwise invisible, a run whose sides do not pair one to one — the
    /// surplus removal keeps no mark — and a line rewritten outright, which deliberately shows no
    /// mark at all. A Swift file, so the marks and the token colours are judged over the same
    /// characters in the same reference image.
    private static let intralineChangesFiles: [ChangedFile] = [
        ChangedFile(
            path: "Sources/Diff/Formatter.swift",
            change: .modified,
            diff: .text([
                DiffHunk(
                    id: 0,
                    oldStart: 4,
                    oldCount: 8,
                    newStart: 4,
                    newCount: 8,
                    heading: "func format(_ line: String) -> String {",
                    lines: [
                        .context(0, old: 4, new: 4, "    let source = line.description"),
                        .removal(1, old: 5, "    let trimmed = source.trimmingCharacters(in: .whitespaces)"),
                        .addition(2, new: 5, "    let trimmed = source.trimmingCharacters(in: .newlines)"),
                        .context(3, old: 6, new: 6, ""),
                        .removal(4, old: 7, "  guard !trimmed.isEmpty else {"),
                        .addition(5, new: 7, "    guard !trimmed.isEmpty else {"),
                        .context(6, old: 8, new: 8, "        return \"\""),
                        .context(7, old: 9, new: 9, "    }"),
                        .removal(8, old: 10, "    return trimmed"),
                        .addition(9, new: 10, "    return trimmed   "),
                        .context(10, old: 11, new: 11, "}")
                    ]
                ),
                DiffHunk(
                    id: 1,
                    oldStart: 20,
                    oldCount: 6,
                    newStart: 20,
                    newCount: 5,
                    heading: "extension Formatter {",
                    lines: [
                        .context(0, old: 20, new: 20, "    /// Layout, as the printer wants it."),
                        .removal(1, old: 21, "    static let indent = 4"),
                        .removal(2, old: 22, "    static let width = 80"),
                        .addition(3, new: 21, "    static let indent = 2"),
                        .context(4, old: 23, new: 22, ""),
                        .removal(5, old: 24, "    func legacy() -> Int { 0 }"),
                        .addition(6, new: 23, "    var modern: String { \"\" }"),
                        .context(7, old: 25, new: 24, "}")
                    ]
                )
            ])
        )
    ]
}

// MARK: - Whole-file text (ADR-010)

extension DemoRepository {
    /// The whole-file answer `.demo(self).read(_:path:)` gives for `path` in this fixture: the
    /// hand-written text below where there is any, otherwise `stitchedLines(of:)`'s fallback.
    /// `nil` only when `path` names no file at all in this fixture. Reused by previews and tests
    /// that need a session's content without going through the seam.
    public func content(for path: String) -> FileText? {
        if let text = Self.fileText(for: path) {
            return FileText(lines: text, hasTrailingNewline: true)
        }
        guard let file = changedFiles.first(where: { $0.path == path }) else { return nil }
        return Self.stitchedContent(of: file)
    }

    /// Hand-written whole-file text for the three files an insert-mode preview case opens —
    /// `.swiftSource`'s edited file, `.scriptSource`'s, and `.mixedChanges`' own. Each contains its
    /// fixture's hunk lines verbatim at the offsets their `newStart` claims, so the card opens on
    /// the right line and `DiffContentTests` agrees with the pane. `nil` for every other path,
    /// which `stitchedLines(of:)` answers for instead.
    private static func fileText(for path: String) -> [String]? {
        switch path {
        case "Sources/CodeReviewKit/Models/Greeting.swift": greetingText
        case "src/api/client.ts": clientText
        case "docs/user-stories.md": userStoriesText
        default: nil
        }
    }

    /// A file's hunks' new-side lines, stitched into whole-file text — the fallback so every
    /// *other* fixture still opens an insert-mode session in a preview (ADR-010). Gaps between
    /// hunks are filled with blank lines, so a hunk's `newStart` still lands on its own line of
    /// the result.
    private static func stitchedContent(of file: ChangedFile) -> FileText {
        var lines: [String] = []
        var hasTrailingNewline = true
        for hunk in file.hunks.sorted(by: { $0.newStart < $1.newStart }) {
            while lines.count + 1 < hunk.newStart {
                lines.append("")
            }
            for (index, line) in hunk.lines.enumerated() {
                guard line.kind == .context || line.kind == .addition else { continue }
                lines.append(line.text)
                let next = hunk.lines.index(after: index)
                hasTrailingNewline = !(hunk.lines.indices.contains(next) && hunk.lines[next].kind == .noNewline)
            }
        }
        return FileText(lines: lines, hasTrailingNewline: hasTrailingNewline)
    }

    private static let greetingText: [String] = [
        "import Foundation",
        "",
        "/* A greeting, and every kind the palette has to say",
        "   something about: a type, a call, a number. */",
        "@MainActor",
        "public struct Greeting: Sendable {",
        "    public let count = 0x1F",
        "    public func render() -> String { Self.banner }",
        "}",
        "",
        "extension Greeting {",
        "    static let banner = \"\"\"",
        "        ┌────────────────────────┐",
        "        │       CodeReview       │",
        "        └────────────────────────┘",
        "",
        "        Type i to edit, t to leave a note.",
        "",
        "        Welcome to the review.",
        "        Press j and k to walk hunks, i to edit.",
        "        \"\"\"",
        "",
        "    static func check() {",
        "        #expect(!banner.isEmpty, \"the banner is not empty\")",
        "    }",
        "}"
    ]

    private static let clientText: [String] = [
        "interface ClientConfig {",
        "    baseURL: string",
        "    retries?: number",
        "}",
        "",
        "type FetchResult<T> = { data: T; cached: boolean }",
        "",
        "@LogCalls()",
        "export class ApiClient {",
        "    constructor(private config: ClientConfig) {}",
        "",
        "    async fetch<T>(path: string): Promise<FetchResult<T>> {",
        "        const url = `${this.config.baseURL}/${path}`",
        "        const clean = path.replace(/^\\/+/, '')",
        "        const response = await fetch(url)",
        "        return { data: await response.json(), cached: false }",
        "    }",
        "}",
        "",
        "interface RetryPolicy {",
        "    attempts: number",
        "    backoffMs: number",
        "}",
        "",
        "function defaultRetryPolicy(): RetryPolicy {",
        "    return { attempts: 3, backoffMs: 200 }",
        "}",
        "",
        "/**",
        " * Parses raw header text into a lookup.",
        " *",
        " * Splits on newlines, then on the first colon per line, and",
        " * trims whitespace around both the key and the value.",
        " *",
        " * A line with no colon in it is skipped rather than thrown.",
        " * Case is preserved; a case-insensitive lookup is the",
        " * caller's own to build.",
        " *",
        " * Repeated header names are not merged — which one wins is",
        " * undefined, and callers should not rely on either.",
        " *",
        " * @param raw - the raw header block",
        " * @returns a plain object of header name to value",
        " * @example",
        " * parseHeaders(\"a: 1\\nb: 2\")",
        "     */",
        "export function parseHeaders(raw: string): Record<string, string> {",
        "    const lines = raw.split(/\\r?\\n/)",
        "    const headers: Record<string, string> = {}",
        "    for (const line of lines) {",
        "        const [key, value] = line.split(/:\\s*/)",
        "        if (key) headers[key.trim()] = value?.trim() ?? ''",
        "    }",
        "    return headers",
        "}"
    ]

    private static let userStoriesText: [String] = [
        "# User Stories — CodeReviewApp",
        "",
        "A living list of what this app has to do, and why.",
        "",
        "## Vision & scope",
        "",
        "- **Problem:** High-volume code review, mostly of code",
        "  the reviewer did not write himself.",
        "",
        "- **Success signal:** A review done without the mouse.",
        "",
        "- **Target user:** A Swift developer doing several",
        "  code reviews a day, keyboard-driven.",
        "  <!-- TODO(review): name the marked state before US-7 -->",
        "- **Core job:** Walk an unfamiliar diff fast.",
        "",
        "## Constraints",
        "",
        "- **Platforms:** macOS only. Explicitly no iOS.",
        "- **Persistence:** local only, in plain files.",
        "- **Offline:** total. Zero outbound connections in v1.",
        "- **Privacy:** reads and writes inside the repo only.",
        "",
        "## Glossary",
        "",
        "- **Hunk:** one contiguous block of changed lines.",
        "- **Mark:** the reviewer's own record of what was read.",
        "- **Session:** an editing surface opened over a hunk.",
        "",
        "## Open questions",
        "",
        "- How does undo interact with a re-read from disk?",
        "- What happens to a mark when its hunk is edited?",
        "",
        "## Non-goals",
        "",
        "- No merge conflict resolution.",
        "- No commit staging UI beyond the review's own marks.",
        "- No support for reviewing more than one repository at once.",
        "",
        "## Roadmap",
        "",
        "- v1: local working tree review only.",
        "- v2: pull request review over the same surface.",
        "- v3: reviewing more than one repository, if it is ever asked for.",
        "",
        "## Terminology notes",
        "",
        "- \"File-mode\", \"hunk-mode\" and \"line-mode\" name the three review modes.",
        "- Never \"scope\", \"level\" or \"selection\" for the same idea.",
        "",
        "## Prior art",
        "",
        "- GitHub's own PR view: good diff rendering, no keyboard model.",
        "- lazygit: the keyboard model this app's marking borrows from.",
        "- Xcode's own diff editor: the source of the intra-line diff look.",
        "",
        "## Style notes",
        "",
        "- American spelling in the manual, British in ordinary prose.",
        "- One sentence per line in this file, to keep diffs to a sentence.",
        "",
        "## Testing",
        "",
        "- Every fixture the UI renders lives in `DemoRepository`.",
        "- A behaviour claim gets a `TestStore` case before it ships.",
        "- Snapshot references are re-recorded on the pinned toolchain only.",
        "",
        "## Release process",
        "",
        "- Tag from `main`; `develop` never ships directly.",
        "- The changelog is written by hand, not generated.",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "## MVP — user stories",
        "### Epic A — Open and see the diff",
        "",
        "#### US-1 · Open a repository and see its changes",
        "",
        "- **As a** reviewer **I want** to point the app at a",
        "  local repository and see its uncommitted changes.",
        "- **Acceptance:**",
        "",
        "  - Given a git repository with uncommitted changes",
        "  - [ ] Renames are shown as renames; binary files are",
        "        listed but not rendered as text",
        "  - [ ] Behaviour on a clean working tree is undefined",
        "",
        "#### US-1.1 · First-use refinements of the review surface",
        "",
        "- **As a** reviewer who just used US-1 **I want** the",
        "  rough edges fixed and the surface split up."
    ]
}

#endif
