import Foundation
import Models

/// One of the reviewer's own pull requests with its age, counted when the host answered.
public struct DatedOwnPullRequest: Equatable, Sendable {
    public let pullRequest: OwnPullRequest
    /// Calendar days since it last changed, so Monday afternoon reads as two days on Wednesday.
    public let ageInDays: Int

    public init(pullRequest: OwnPullRequest, ageInDays: Int) {
        self.pullRequest = pullRequest
        self.ageInDays = ageInDays
    }
}

/// One *Your Turn* or *Waiting* row, resolved for the view.
public struct OwnPullRequestContent: Identifiable, Equatable, Sendable {
    public let id: URL
    public let row: ChooserRowContent

    public var selection: ChooserSelection { .ownPullRequest(id) }
}

/// Why a row is in its group; the view words it.
public enum ChooserReason: Equatable, Sendable {
    case draft
    case conflict(base: String)
    case checksFailing(check: String?)
    case checksRunning
    case behind(base: String)
    case autoMerge
    case readyToMerge
    /// The human review's author.
    case reviewBy(String)
    case noReviewer
    case awaitingReview
}

extension DatedOwnPullRequest {
    /// `true` for *Your Turn*, `false` for *Waiting*: a reason to act always outweighs a reason to wait.
    var isYourTurn: Bool {
        let facts = pullRequest
        if facts.isDraft || facts.unresolvedThreads > 0 || facts.hasConflicts || facts.isBehindBase { return true }
        if case .failing = facts.checks { return true }
        if !facts.hasRequestedReviewer, facts.review == nil { return true }
        if facts.autoMerge { return false }
        return facts.review != nil
    }

    /// Inside *Your Turn*, the strongest human review first and drafts last.
    var yourTurnOrder: [Int] {
        let urgency: Int
        switch pullRequest.review?.verdict {
        case .changesRequested: urgency = 0
        case .approved: urgency = 1
        case .commented: urgency = 2
        case nil: urgency = 3
        }
        return [pullRequest.isDraft ? 1 : 0, urgency]
    }

    var owner: String? { PullRequestLocator(url: pullRequest.url)?.owner }

    var content: OwnPullRequestContent {
        OwnPullRequestContent(id: pullRequest.url, row: ChooserRowContent(
            label: ChooserRowContent.label(of: pullRequest.url),
            title: ChooserRowContent.shownTitle(pullRequest.title),
            detail: .reasons(reasons),
            bar: .state(pullRequest.isDraft ? .draft : .open),
            date: pullRequest.updated,
            ageInDays: ageInDays,
            review: ChooserReviewColumn(verdict: pullRequest.review?.verdict, unresolvedThreads: pullRequest.unresolvedThreads)
        ))
    }

    private var isReadyToMerge: Bool {
        let facts = pullRequest
        return facts.review?.verdict == .approved && facts.checks == .passing && !facts.hasConflicts
            && !facts.isBehindBase && facts.unresolvedThreads == 0
    }

    private var reasons: [ChooserReason] {
        let facts = pullRequest
        var reasons: [ChooserReason] = []
        if facts.isDraft { reasons.append(.draft) }
        if facts.hasConflicts { reasons.append(.conflict(base: facts.base)) }
        switch facts.checks {
        case let .failing(check): reasons.append(.checksFailing(check: check))
        case .running: reasons.append(.checksRunning)
        case .passing: break
        }
        if facts.isBehindBase { reasons.append(.behind(base: facts.base)) }
        // A draft is not offered for review yet, so nothing about merging or reviewing it is said.
        guard !facts.isDraft else { return reasons }
        if facts.autoMerge {
            reasons.append(.autoMerge)
        } else if isReadyToMerge {
            reasons.append(.readyToMerge)
        }
        if let review = facts.review {
            reasons.append(.reviewBy(review.author))
        } else {
            reasons.append(facts.hasRequestedReviewer ? .awaitingReview : .noReviewer)
        }
        return reasons
    }
}
