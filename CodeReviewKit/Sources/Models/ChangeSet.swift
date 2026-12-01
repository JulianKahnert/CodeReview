/// What the seam answers with: every file that differs, and anything the *list itself* has to
/// admit about being incomplete.
///
/// `[ChangedFile]` alone could not carry that admission, and there is nowhere else to put it: a
/// review that showed 300 of 700 changed files without saying so would let a reviewer sign off
/// on changes they were never shown. A working tree is always read whole, so `.libGit2`
/// answers with `notice: nil` — the honesty is only ever needed of a remote host.
public struct ChangeSet: Equatable, Sendable {
    public var files: [ChangedFile]
    public var notice: Notice?
    /// The comments already on the changes — empty for a working tree, `nil` where they could not be
    /// read, which is not the same thing. Here rather than behind a seventh endpoint
    /// because the poll that keeps the diff live already fires when one lands (ADR-006).
    public var threads: [ReviewThread]?
    /// What the pull request says about itself — `nil` for a working tree, which is not one. Here
    /// rather than behind an endpoint of its own for `threads`' reason (ADR-006).
    public var pullRequest: PullRequestFacts?

    public init(
        files: [ChangedFile],
        notice: Notice? = nil,
        threads: [ReviewThread]? = [],
        pullRequest: PullRequestFacts? = nil
    ) {
        self.files = files
        self.notice = notice
        self.threads = threads
        self.pullRequest = pullRequest
    }

    /// Why the list is not simply every file that differs. Each case is something the reviewer
    /// has to be told, never something to recover from silently.
    public enum Notice: Equatable, Sendable {
        /// The host withheld part of the file list — GitHub caps a comparison at 300 files and a
        /// pull request's file list at 3,000.
        case truncated(shown: Int, total: Int)
        /// The commit the last review was left at is gone — a force-push, then garbage
        /// collection — so there is nothing to measure "since then" from. The whole pull
        /// request is shown instead.
        case incrementalUnavailable
        /// Nothing has been reviewed yet, so "since your last review" has no baseline. The whole
        /// pull request is shown instead.
        case noReviewYet
        /// The comment threads could not be read, while the files could. The review opens without
        /// them, and says so: silence would be indistinguishable from a pull request nobody has
        /// commented on (issue #58).
        case commentsUnavailable
    }
}
