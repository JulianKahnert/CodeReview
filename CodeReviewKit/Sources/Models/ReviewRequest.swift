import Foundation

/// One pull request waiting on this reviewer. Never written down: the answer belongs to the host
/// and goes stale as soon as somebody else reviews it.
public struct ReviewRequest: Equatable, Identifiable, Sendable {
    public let url: URL
    public let title: String
    /// What the search orders by, and what the row dates itself with.
    public let updated: Date
    /// Whether its author has offered it for review yet. The whole of what a waiting row's colour
    /// turns on, because the search only ever answers with open pull requests.
    public let isDraft: Bool
    /// Who asked for the review, by login — `nil` where the host named nobody.
    public let requester: String?
    /// `nil` until a person other than its author has reviewed it.
    public let review: HumanReview?
    /// Unresolved review threads, a bot's included.
    public let unresolvedThreads: Int

    public var id: URL { url }

    public init(
        url: URL,
        title: String,
        updated: Date,
        isDraft: Bool = false,
        requester: String? = nil,
        review: HumanReview? = nil,
        unresolvedThreads: Int = 0
    ) {
        self.url = url
        self.title = title
        self.updated = updated
        self.isDraft = isDraft
        self.requester = requester
        self.review = review
        self.unresolvedThreads = unresolvedThreads
    }
}
