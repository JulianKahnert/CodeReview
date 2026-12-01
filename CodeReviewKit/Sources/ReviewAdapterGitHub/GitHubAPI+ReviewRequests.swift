import Foundation
import Models

extension GitHubAPI {
    /// How many review requests the chooser asks for — the length of the list it already keeps, so
    /// the groups cannot outgrow each other.
    static let reviewRequestLimit = [RecentReview].displayLimit
    /// GitHub's own search for "somebody asked me to review this": open pull requests, not issues,
    /// with the token's owner among the requested reviewers, most recently updated first.
    static let reviewRequestQuery = "is:open is:pr review-requested:@me sort:updated-desc"
    /// How far back a pull request's timeline is read for the request that names the reviewer.
    static let reviewRequestEventLimit = 25

    /// The review requests *Your Turn* lists after the reviewer's own pull requests, each with who
    /// asked — GraphQL, because only the timeline says that.
    static func reviewRequests(
        token: String,
        limit: Int = reviewRequestLimit,
        fetch: @escaping Fetch = GitHubAPI.urlSession
    ) async throws -> [ReviewRequest] {
        let answer = try await graphQL(
            """
            query {
              viewer { login }
              search(query: "\(reviewRequestQuery)", type: ISSUE, first: \(limit)) {
                nodes {
                  ... on PullRequest {
                    url title isDraft updatedAt
                    author { login }
                    \(ReviewFacts.fields)
                    timelineItems(itemTypes: [REVIEW_REQUESTED_EVENT], last: \(reviewRequestEventLimit)) {
                      nodes {
                        ... on ReviewRequestedEvent {
                          actor { login }
                          requestedReviewer { __typename ... on User { login } }
                        }
                      }
                    }
                  }
                }
              }
            }
            """,
            as: ReviewRequestSearchAnswer.self,
            describedAs: "POST /graphql search",
            token: token,
            fetch: fetch
        )
        return answer.search.nodes.compactMap { $0.reviewRequest(viewer: answer.viewer.login) }
    }
}

private struct ReviewRequestSearchAnswer: Decodable, Sendable {
    let viewer: ReviewFacts.Login
    let search: Search

    struct Search: Decodable, Sendable {
        let nodes: [ReviewRequestNode]
    }
}

/// Every field optional, for `OwnPullRequestNode`'s reason.
private struct ReviewRequestNode: Decodable, Sendable {
    let url: URL?
    let title: String?
    let isDraft: Bool?
    let updatedAt: Date?
    let author: ReviewFacts.Login?
    let latestReviews: ReviewFacts.Reviews?
    let reviewThreads: ReviewFacts.Threads?
    let timelineItems: Timeline?

    struct Timeline: Decodable, Sendable {
        let nodes: [Event]?
    }

    struct Event: Decodable, Sendable {
        let actor: ReviewFacts.Login?
        let requestedReviewer: Reviewer?
    }

    /// A user carries a login; a team does not, and is told apart by its type.
    struct Reviewer: Decodable, Sendable {
        let typename: String?
        let login: String?

        enum CodingKeys: String, CodingKey {
            case typename = "__typename"
            case login
        }
    }

    func reviewRequest(viewer: String) -> ReviewRequest? {
        guard let url, let title, let updatedAt else { return nil }
        // The search is `is:open`, so the only thing left to tell about a row's state is whether
        // its author has offered it yet.
        return ReviewRequest(
            url: url,
            title: title,
            updated: updatedAt,
            isDraft: isDraft ?? false,
            requester: requester(viewer: viewer),
            review: latestReviews?.human(excludingAuthor: author?.login),
            unresolvedThreads: reviewThreads?.unresolved ?? 0
        )
    }

    /// The latest request naming the reviewer; else the latest made of a team, which is how the
    /// reviewer is asked without being named.
    private func requester(viewer: String) -> String? {
        let events = (timelineItems?.nodes ?? []).reversed()
        let named = events.first { $0.requestedReviewer?.login?.caseInsensitiveCompare(viewer) == .orderedSame }
        let team = events.first { $0.requestedReviewer?.typename == "Team" }
        return (named ?? team)?.actor?.login
    }
}
