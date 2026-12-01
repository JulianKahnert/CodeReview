import Testing

/// Duplicated from `ReviewUITests/FeatureTags.swift`, the canonical registry — a test
/// target cannot see another target's sources (ADR-001).
extension Tag {
    /// Point the app at a repository and see its uncommitted changes as a unified diff.
    @Tag static var openRepository: Self
    /// What is remembered is the reviewer's *grant* to the folder, not its path — and a folder
    /// chosen inside a repository is asked once for the toplevel the review needs.
    @Tag static var repositoryGrant: Self
    /// A linked worktree — or a submodule, which has the identical shape — keeps its git data in
    /// another repository, which is asked for once and held beside the review.
    @Tag static var linkedWorktree: Self
    /// `l` descends into a hunk's lines and `Space` stages the one under the cursor; what that
    /// leaves shows one ring out as an in-progress checkbox, with the staged lines dimmed.
    @Tag static var lineStaging: Self
    /// `i` opens the file in a card that comes out of the hunk; leaving commits the buffer.
    @Tag static var editSession: Self
    /// `o` opens the file in Xcode, at the line you are reading. Clicking the diff band's path
    /// only copies it, in both modes.
    @Tag static var openInEditor: Self
    /// With Xcode's DerivedData folder granted, the project is found rather than configured: the
    /// workspace whose resolved packages include the repository.
    @Tag static var xcodeProjectDiscovery: Self
    /// The review always reflects the working tree; an external edit re-reads it.
    @Tag static var liveReload: Self
    /// A viewed hunk is a staged hunk: marks live in git's index.
    @Tag static var marksInIndex: Self
    /// A path the app cannot stage without changing what it means — one behind a git filter it
    /// cannot run — refuses the mark instead of writing something else.
    @Tag static var unmarkablePath: Self
    /// Content staged and then reverted on disk renders as read-only removal rows under its own
    /// banner instead of an empty diff; Space, line-mode and insert all refuse on it.
    @Tag static var residueRows: Self
    /// The chooser drops a row whose folder is gone before it offers it, silently — a removed
    /// worktree above all.
    @Tag static var staleRecentRows: Self
    /// Approving a working tree commits the index — every viewed hunk, and nothing else.
    @Tag static var conclude: Self
    /// An empty Recent group offers to create the example repository, which opens at once.
    @Tag static var exampleRepository: Self
    /// With the global ignore file granted in Settings, what it ignores stays out of a working-tree
    /// review too.
    @Tag static var globalIgnoreGrant: Self
    /// The chooser filters by owner; a working tree is filed under its GitHub `origin`'s owner.
    @Tag static var ownerFilter: Self
}
