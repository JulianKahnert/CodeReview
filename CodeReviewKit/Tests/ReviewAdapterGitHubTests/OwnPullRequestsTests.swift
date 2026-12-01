import ConcurrencyExtras
import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// The reviewer's own open pull requests, as the chooser's *Your Turn* and *Waiting* groups ask
/// for them: one GraphQL search, paged to the end, fail-soft above it.
@Suite("Own pull requests")
struct OwnPullRequestsTests {
    @Test("A recorded search answer decodes into the facts the groups are sorted by", .tags(.ownPullRequests, .humanReview))
    func aRecordedAnswerDecodes() async throws {
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in .json(Self.recordedAnswer) }

        let pullRequests = try await GitHubAPI.ownPullRequests(token: "scripted-token", fetch: fetch)

        let url = { (string: String) in try #require(URL(string: string)) }
        #expect(try pullRequests == [
            OwnPullRequest(
                url: url("https://github.com/JulianKahnert/swift-tools/pull/8"),
                title: "Add a lint rule for force unwraps",
                updated: Date(timeIntervalSince1970: 1_793_202_252),
                isDraft: true,
                base: "main",
                checks: .failing(check: "RuleTests")
            ),
            OwnPullRequest(
                url: url("https://github.com/JulianKahnert/home-automation/pull/23"),
                title: "Turn the heating down at night",
                updated: Date(timeIntervalSince1970: 1_793_191_092),
                isDraft: false,
                base: "develop",
                hasConflicts: true,
                isBehindBase: false,
                checks: .running,
                hasRequestedReviewer: true,
                autoMerge: true,
                review: .init(.changesRequested, by: "tom"),
                unresolvedThreads: 2
            ),
            OwnPullRequest(
                url: url("https://github.com/JulianKahnert/pdf-archiver/pull/17"),
                title: "Read the document date from the scan",
                updated: Date(timeIntervalSince1970: 1_793_104_692),
                isDraft: false,
                base: "main",
                isBehindBase: true,
                checks: .passing,
                hasRequestedReviewer: false,
                review: .init(.approved, by: "lena")
            )
        ])
    }

    @Test("The search is GitHub's own for open pull requests the token's owner wrote, paged to the end",
          .tags(.ownPullRequests))
    func everyPageIsAskedFor() async throws {
        let calls = LockIsolated<[GitHubCall]>([])
        let fetch = gitHubTransport(logging: calls) { call in
            call.body.contains("\"after\":null")
                ? .graphQL(Self.page(hasNextPage: true, cursor: "Y3Vyc29yOjUw", nodes: [Self.node(number: 1)]))
                : .graphQL(Self.page(hasNextPage: false, cursor: nil, nodes: [Self.node(number: 2)]))
        }

        let pullRequests = try await GitHubAPI.ownPullRequests(token: "scripted-token", fetch: fetch)

        #expect(pullRequests.map(\.url.lastPathComponent) == ["1", "2"])
        #expect(calls.value.count == 2)
        #expect(calls.value.allSatisfy { $0.names("author:@me is:pr is:open") })
        #expect(calls.value.last?.body.contains("\"after\":\"Y3Vyc29yOjUw\"") == true)
        // `mergeStateStatus` — behind base — is only in the schema behind this preview.
        #expect(calls.value.first?.headers["Accept"] == "application/vnd.github.merge-info-preview+json")
    }

    @Test("The author's own reply in a thread is never the human review", .tags(.ownPullRequests, .humanReview))
    func theAuthorsOwnReviewIsNoReview() async throws {
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in
            .graphQL(Self.page(hasNextPage: false, cursor: nil, nodes: [
                Self.node(number: 1, author: "juka", reviews: [("COMMENTED", "juka")]),
                Self.node(number: 2, author: "juka", reviews: [("COMMENTED", "juka"), ("COMMENTED", "mia")])
            ]))
        }

        let pullRequests = try await GitHubAPI.ownPullRequests(token: "scripted-token", fetch: fetch)

        #expect(pullRequests.map(\.review) == [nil, HumanReview(.commented, by: "mia")])
    }

    @Test("No token, a refusal or a spent rate limit are all no pull requests", .tags(.ownPullRequests))
    func everyFailureIsEmpty() async throws {
        let mine = OwnPullRequest(
            url: try gitHubLocator().webURL,
            title: "Widen the context",
            updated: .distantPast,
            isDraft: false,
            base: "main"
        )
        let asked = LockIsolated(false)

        let noToken = await ReviewRequests.ownPullRequests(token: { nil }, asking: { _ in
            asked.setValue(true)
            return [mine]
        })
        let refused = await ReviewRequests.ownPullRequests(token: { "a-token" }, asking: { _ in
            throw ReviewError.rateLimited(resumesAt: nil)
        })
        let answered = await ReviewRequests.ownPullRequests(token: { "a-token" }, asking: { _ in [mine] })

        #expect(noToken == nil)
        #expect(asked.value == false)
        #expect(refused == nil)
        #expect(answered == [mine])
    }

    /// A search answer in the shape GitHub sent it, the names changed: a draft only bots reviewed,
    /// a conflicting one whose unresolved threads include a bot's, and one behind its base.
    private static let recordedAnswer = """
    {"data":{"search":{"pageInfo":{"hasNextPage":false,"endCursor":"Y3Vyc29yOjM="},"nodes":[
      {"url":"https://github.com/JulianKahnert/swift-tools/pull/8","title":"Add a lint rule for force unwraps",
       "isDraft":true,"updatedAt":"2026-10-28T15:44:12Z","baseRefName":"main","mergeable":"MERGEABLE",
       "mergeStateStatus":"BLOCKED","autoMergeRequest":null,"reviewRequests":{"totalCount":1},
       "latestReviews":{"nodes":[
         {"state":"CHANGES_REQUESTED","author":{"__typename":"Bot","login":"coderabbitai"}},
         {"state":"COMMENTED","author":{"__typename":"Bot","login":"copilot-pull-request-reviewer"}},
         {"state":"APPROVED","author":{"__typename":"User","login":"renovate[bot]"}},
         {"state":"COMMENTED","author":{"__typename":"User","login":"Copilot"}}]},
       "reviewThreads":{"nodes":[{"isResolved":true}]},
       "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE","contexts":{"nodes":[
         {"__typename":"CheckRun","name":"Lint","conclusion":"SUCCESS"},
         {"__typename":"CheckRun","name":"RuleTests","conclusion":"FAILURE"},
         {"__typename":"StatusContext","context":"ci/legacy","state":"ERROR"}]}}}}]}},
      {"url":"https://github.com/JulianKahnert/home-automation/pull/23","title":"Turn the heating down at night",
       "isDraft":false,"updatedAt":"2026-10-28T12:38:12Z","baseRefName":"develop","mergeable":"CONFLICTING",
       "mergeStateStatus":"DIRTY","autoMergeRequest":{"enabledAt":"2026-10-27T20:03:42Z"},
       "reviewRequests":{"totalCount":2},
       "latestReviews":{"nodes":[
         {"state":"APPROVED","author":{"__typename":"User","login":"lena"}},
         {"state":"CHANGES_REQUESTED","author":{"__typename":"User","login":"tom"}},
         {"state":"COMMENTED","author":{"__typename":"Bot","login":"github-actions"}}]},
       "reviewThreads":{"nodes":[{"isResolved":false},{"isResolved":true},{"isResolved":false}]},
       "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"PENDING","contexts":{"nodes":[
         {"__typename":"CheckRun","name":"Build","conclusion":null}]}}}}]}},
      {"url":"https://github.com/JulianKahnert/pdf-archiver/pull/17","title":"Read the document date from the scan",
       "isDraft":false,"updatedAt":"2026-10-27T12:38:12Z","baseRefName":"main","mergeable":"MERGEABLE",
       "mergeStateStatus":"BEHIND","autoMergeRequest":null,"reviewRequests":{"totalCount":0},
       "latestReviews":{"nodes":[
         {"state":"COMMENTED","author":{"__typename":"User","login":"mia"}},
         {"state":"DISMISSED","author":{"__typename":"User","login":"ben"}},
         {"state":"APPROVED","author":{"__typename":"User","login":"lena"}},
         {"state":"COMMENTED","author":null}]},
       "reviewThreads":{"nodes":[]},
       "commits":{"nodes":[{"commit":{"statusCheckRollup":null}}]}},
      {}
    ]}}}
    """

    private static func page(hasNextPage: Bool, cursor: String?, nodes: [String]) -> String {
        let end = cursor.map { "\"\($0)\"" } ?? "null"
        return """
        {"search":{"pageInfo":{"hasNextPage":\(hasNextPage),"endCursor":\(end)},"nodes":[\(nodes.joined(separator: ","))]}}
        """
    }

    private static func node(number: Int, author: String = "juka", reviews: [(state: String, login: String)] = []) -> String {
        let reviews = reviews.map { #"{"state":"\#($0.state)","author":{"__typename":"User","login":"\#($0.login)"}}"# }
        return """
        {"url":"https://github.com/octo/review/pull/\(number)","title":"Pull request \(number)","isDraft":false,
         "updatedAt":"2026-10-28T12:00:00Z","baseRefName":"main","mergeable":"MERGEABLE","mergeStateStatus":"CLEAN",
         "author":{"login":"\(author)"},"latestReviews":{"nodes":[\(reviews.joined(separator: ","))]},
         "autoMergeRequest":null,"reviewRequests":{"totalCount":1},"commits":{"nodes":[]}}
        """
    }
}
