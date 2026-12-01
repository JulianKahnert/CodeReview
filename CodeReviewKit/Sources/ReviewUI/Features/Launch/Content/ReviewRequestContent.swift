import Foundation
import Models

/// A review request with its age, counted when the host answered.
public struct DatedReviewRequest: Equatable, Sendable {
    public let request: ReviewRequest
    /// Calendar days since it last changed, counted as the reviewer's own pull requests are.
    public let ageInDays: Int

    public init(request: ReviewRequest, ageInDays: Int) {
        self.request = request
        self.ageInDays = ageInDays
    }
}

extension DatedReviewRequest {
    var owner: String? { PullRequestLocator(url: request.url)?.owner }

    /// The *Your Turn* row it becomes, after the reviewer's own pull requests.
    var content: ChooserGroupRow {
        ChooserGroupRow(selection: .request(request.url), row: ChooserRowContent(
            label: ChooserRowContent.label(of: request.url),
            title: ChooserRowContent.shownTitle(request.title),
            detail: .reviewRequested(requester: request.requester),
            bar: .state(request.isDraft ? .draft : .open),
            date: request.updated,
            ageInDays: ageInDays,
            review: ChooserReviewColumn(verdict: request.review?.verdict, unresolvedThreads: request.unresolvedThreads)
        ))
    }
}
