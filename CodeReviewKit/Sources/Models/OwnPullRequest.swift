import Foundation

/// One open pull request the reviewer wrote, with the facts that decide whether its next move is
/// theirs. Never written down, for `ReviewRequest`'s reason: the host's answer goes stale.
public struct OwnPullRequest: Equatable, Identifiable, Sendable {
    public enum Checks: Equatable, Sendable {
        /// Also a head commit nothing ran on: nothing failed, and nothing is still running.
        case passing
        case running
        /// The first failing check's name, where the host named one.
        case failing(check: String?)
    }

    public let url: URL
    public let title: String
    public let updated: Date
    public let isDraft: Bool
    /// The branch it targets, which the conflict and behind-base reasons name.
    public let base: String
    public let hasConflicts: Bool
    public let isBehindBase: Bool
    public let checks: Checks
    public let hasRequestedReviewer: Bool
    public let autoMerge: Bool
    /// `nil` until a person has reviewed it; a bot's review never sets it.
    public let review: HumanReview?
    /// Unresolved review threads, a bot's included.
    public let unresolvedThreads: Int

    public var id: URL { url }

    public init(
        url: URL,
        title: String,
        updated: Date,
        isDraft: Bool,
        base: String,
        hasConflicts: Bool = false,
        isBehindBase: Bool = false,
        checks: Checks = .passing,
        hasRequestedReviewer: Bool = true,
        autoMerge: Bool = false,
        review: HumanReview? = nil,
        unresolvedThreads: Int = 0
    ) {
        self.url = url
        self.title = title
        self.updated = updated
        self.isDraft = isDraft
        self.base = base
        self.hasConflicts = hasConflicts
        self.isBehindBase = isBehindBase
        self.checks = checks
        self.hasRequestedReviewer = hasRequestedReviewer
        self.autoMerge = autoMerge
        self.review = review
        self.unresolvedThreads = unresolvedThreads
    }
}
