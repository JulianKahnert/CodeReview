import Foundation
import Models

extension GitHubAPI {
    /// GitHub's own search for the open pull requests the token's owner wrote.
    static let ownPullRequestQuery = "author:@me is:pr is:open"
    /// The search's own page size; every page is asked for, so none disappears silently.
    static let ownPullRequestPageSize = 50

    /// What the chooser's *Your Turn* and *Waiting* groups are sorted from, most recently updated
    /// first. One query behind the `merge-info` preview, which is the only way to learn behind-base.
    static func ownPullRequests(
        token: String,
        fetch: @escaping Fetch = GitHubAPI.urlSession
    ) async throws -> [OwnPullRequest] {
        var pullRequests: [OwnPullRequest] = []
        var after: GraphQLValue = .null
        while true {
            let answer = try await graphQL(
                """
                query($after: String) {
                  search(query: "\(ownPullRequestQuery)", type: ISSUE, first: \(ownPullRequestPageSize), after: $after) {
                    pageInfo { hasNextPage endCursor }
                    nodes {
                      ... on PullRequest {
                        url title isDraft updatedAt baseRefName mergeable mergeStateStatus
                        author { login }
                        autoMergeRequest { enabledAt }
                        reviewRequests(first: 1) { totalCount }
                        \(ReviewFacts.fields)
                        commits(last: 1) { nodes { commit { statusCheckRollup { state contexts(first: 50) { nodes {
                          __typename
                          ... on CheckRun { name conclusion }
                          ... on StatusContext { context state }
                        } } } } } }
                      }
                    }
                  }
                }
                """,
                ["after": after],
                as: OwnSearchAnswer.self,
                describedAs: "POST /graphql search",
                accepting: mergeInfoPreview,
                token: token,
                fetch: fetch
            )
            pullRequests += answer.search.nodes.compactMap(\.ownPullRequest)
            guard answer.search.pageInfo.hasNextPage, let cursor = answer.search.pageInfo.endCursor else { break }
            after = .string(cursor)
        }
        return pullRequests
    }
}

/// The review fields both of the chooser's searches read, so a review request's column and an own
/// pull request's are decided the same way.
enum ReviewFacts {
    static let fields = """
    latestReviews(first: 100) { nodes { state author { __typename login } } }
    reviewThreads(first: 100) { nodes { isResolved } }
    """

    struct Reviews: Decodable, Sendable {
        let nodes: [Review]?

        /// The strongest of the people's latest reviews, the author's own reply excluded; on a tie,
        /// the first the host listed.
        func human(excludingAuthor author: String?) -> HumanReview? {
            let strength = HumanReview.Verdict.allCases
            return (nodes ?? [])
                .filter { $0.author?.login.caseInsensitiveCompare(author ?? "") != .orderedSame }
                .compactMap(\.human)
                .min { (strength.firstIndex(of: $0.verdict) ?? 0) < (strength.firstIndex(of: $1.verdict) ?? 0) }
        }
    }

    /// The latest review one author left; `author` is `nil` for a deleted account.
    struct Review: Decodable, Sendable {
        let state: String
        let author: Author?

        var human: HumanReview? {
            guard let author, !author.isBot else { return nil }
            switch state {
            case "CHANGES_REQUESTED": return HumanReview(.changesRequested, by: author.login)
            case "APPROVED": return HumanReview(.approved, by: author.login)
            case "COMMENTED": return HumanReview(.commented, by: author.login)
            default: return nil
            }
        }
    }

    struct Author: Decodable, Sendable {
        let typename: String?
        let login: String

        enum CodingKeys: String, CodingKey {
            case typename = "__typename"
            case login
        }

        /// GraphQL names an app `Bot` and drops REST's `[bot]` suffix; Copilot reviews as either.
        var isBot: Bool {
            typename == "Bot" || login.hasSuffix("[bot]")
                || ["copilot", "copilot-pull-request-reviewer"].contains(login.lowercased())
        }
    }

    struct Threads: Decodable, Sendable {
        let nodes: [Thread]?

        var unresolved: Int { nodes?.count { !$0.isResolved } ?? 0 }
    }

    struct Thread: Decodable, Sendable {
        let isResolved: Bool
    }

    struct Login: Decodable, Sendable {
        let login: String
    }
}

private struct OwnSearchAnswer: Decodable, Sendable {
    let search: Search

    struct Search: Decodable, Sendable {
        let pageInfo: PageInfo
        let nodes: [OwnPullRequestNode]
    }

    struct PageInfo: Decodable, Sendable {
        let hasNextPage: Bool
        let endCursor: String?
    }
}

/// Every field optional: a search for `is:pr` can still hand back a node of another type, which
/// arrives as `{}` and is skipped.
private struct OwnPullRequestNode: Decodable, Sendable {
    let url: URL?
    let title: String?
    let isDraft: Bool?
    let updatedAt: Date?
    let baseRefName: String?
    let mergeable: String?
    let mergeStateStatus: String?
    let author: ReviewFacts.Login?
    let autoMergeRequest: AutoMerge?
    let reviewRequests: Count?
    let latestReviews: ReviewFacts.Reviews?
    let reviewThreads: ReviewFacts.Threads?
    let commits: Commits?

    struct AutoMerge: Decodable, Sendable {
        let enabledAt: Date?
    }

    struct Count: Decodable, Sendable {
        let totalCount: Int
    }

    struct Commits: Decodable, Sendable {
        let nodes: [CommitNode]?
    }

    struct CommitNode: Decodable, Sendable {
        let commit: Commit
    }

    struct Commit: Decodable, Sendable {
        let statusCheckRollup: Rollup?
    }

    struct Rollup: Decodable, Sendable {
        let state: String
        let contexts: Contexts?
    }

    struct Contexts: Decodable, Sendable {
        let nodes: [Context]?
    }

    /// A check run carries `name` and `conclusion`, a commit status `context` and `state`.
    struct Context: Decodable, Sendable {
        let name: String?
        let conclusion: String?
        let context: String?
        let state: String?

        var failingName: String? {
            if let conclusion, Self.failingConclusions.contains(conclusion) { return name }
            if let state, ["FAILURE", "ERROR"].contains(state) { return context }
            return nil
        }

        private static let failingConclusions: Set = ["FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"]
    }

    var ownPullRequest: OwnPullRequest? {
        guard let url, let title, let updatedAt else { return nil }
        return OwnPullRequest(
            url: url,
            title: title,
            updated: updatedAt,
            isDraft: isDraft ?? false,
            base: baseRefName ?? "",
            hasConflicts: mergeable == "CONFLICTING" || mergeStateStatus == "DIRTY",
            isBehindBase: mergeStateStatus == "BEHIND",
            checks: checks,
            hasRequestedReviewer: (reviewRequests?.totalCount ?? 0) > 0,
            autoMerge: autoMergeRequest != nil,
            review: latestReviews?.human(excludingAuthor: author?.login),
            unresolvedThreads: reviewThreads?.unresolved ?? 0
        )
    }

    /// No rollup is a head commit nothing ran on, which leaves nothing to fix and nothing to wait for.
    private var checks: OwnPullRequest.Checks {
        let rollup = commits?.nodes?.first?.commit.statusCheckRollup
        switch rollup?.state {
        case "FAILURE", "ERROR":
            return .failing(check: rollup?.contexts?.nodes?.lazy.compactMap(\.failingName).first)

        case "PENDING", "EXPECTED":
            return .running

        default:
            return .passing
        }
    }
}
