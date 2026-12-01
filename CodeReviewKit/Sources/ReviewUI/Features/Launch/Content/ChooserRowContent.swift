import Foundation
import Models

/// What one chooser row shows, whichever group it sits in: every group draws the same row, so a
/// pull request reads the same wherever the chooser lists it.
public struct ChooserRowContent: Equatable, Sendable {
    /// What the row is: `repo#n` for a pull request, the folder's name for a working tree.
    public let label: String
    /// The pull request's own title beside the label; `nil` for a working tree, and where the host
    /// has not answered with one.
    public let title: String?
    public let detail: ChooserRowDetail
    public let bar: ChooserBar
    /// Left as a `Date`, not words: the SDK says "2 hours ago" in the reviewer's own locale.
    public let date: Date
    /// Calendar days since it last changed, worded in place of `date` where the group counts days.
    public let ageInDays: Int?
    /// The review column of a *Your Turn* or *Waiting* row; `nil` where the group has none.
    public let review: ChooserReviewColumn?

    public init(
        label: String,
        title: String? = nil,
        detail: ChooserRowDetail,
        bar: ChooserBar,
        date: Date,
        ageInDays: Int? = nil,
        review: ChooserReviewColumn? = nil
    ) {
        self.label = label
        self.title = title
        self.detail = detail
        self.bar = bar
        self.date = date
        self.ageInDays = ageInDays
        self.review = review
    }
}

/// The human review's verdict, `nil` for none yet, and the unresolved comments under it.
public struct ChooserReviewColumn: Equatable, Sendable {
    public let verdict: HumanReview.Verdict?
    public let unresolvedThreads: Int

    public init(verdict: HumanReview.Verdict?, unresolvedThreads: Int) {
        self.verdict = verdict
        self.unresolvedThreads = unresolvedThreads
    }
}

/// The dimmed line under a row's label; the view words it.
public enum ChooserRowDetail: Equatable, Sendable {
    /// The folder a working tree sits in.
    case folder(String)
    /// `owner/repo`, where the host has said nothing about the pull request.
    case repository(String)
    /// Where the pull request stands, and the branch it targets where that is known.
    case pullRequest(PullRequestFacts.State, base: String?)
    /// A review request, and who asked for it where the host named them.
    case reviewRequested(requester: String?)
    /// Why one of the reviewer's own pull requests is in its group.
    case reasons([ChooserReason])
}

/// A chooser row's leading bar.
public enum ChooserBar: Equatable, Sendable {
    case state(PullRequestFacts.State)
    /// A local repository, which has no pull-request state.
    case local
    /// A pull request the host has not answered about: no colour pretends to know its state.
    case unknown
}

extension ChooserRowContent {
    /// `repo#n`, or the whole address where it no longer parses — a row still has to list.
    static func label(of pullRequest: URL) -> String {
        PullRequestLocator(url: pullRequest)?.rowLabel ?? pullRequest.absoluteString
    }

    /// The host's title, `nil` where it is blank.
    static func shownTitle(_ title: String) -> String? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }
}

extension PullRequestLocator {
    /// The short name a chooser row leads with — the owner is the filter's, not the row's.
    var rowLabel: String { "\(repository)#\(number)" }
}
