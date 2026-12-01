import ConcurrencyExtras
import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// What the chooser's review requests are asked for, and what it does with every answer that is not a
/// list. Scripted end to end: a test that needed a token would be a test nobody
/// could run.
@Suite("Review requests")
struct ReviewRequestsTests {
    @Test("The search asks GitHub for the open pull requests waiting on the reviewer", .tags(.reviewRequests))
    func theSearchIsGitHubsOwn() async throws {
        let calls = LockIsolated<[GitHubCall]>([])
        let fetch = gitHubTransport(logging: calls) { _ in .json(Self.recordedAnswer) }

        let requests = try await GitHubAPI.reviewRequests(token: "scripted-token", limit: 10, fetch: fetch)

        let call = try #require(calls.value.first)
        #expect(call.method == "POST")
        #expect(call.path == "/graphql")
        #expect(call.names("is:open is:pr review-requested:@me sort:updated-desc"))
        #expect(call.names("first: 10"))
        #expect(call.headers["Authorization"] == "Bearer scripted-token")
        #expect(requests.map(\.title) == ["Widen the context around a change", "Not offered yet", "Asked by the team"])
        #expect(requests.map(\.url.absoluteString) == [
            "https://github.com/octo/review/pull/41",
            "https://github.com/octo/review/pull/42",
            "https://github.com/octo/tools/pull/7"
        ])
        #expect(requests.first?.updated == Date(timeIntervalSince1970: 1_777_887_000))
    }

    @Test("Each review request names who asked: the reviewer's own request, else a team's, else nobody",
          .tags(.reviewRequests))
    func eachRequestNamesItsRequester() async throws {
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in .json(Self.recordedAnswer) }

        let requests = try await GitHubAPI.reviewRequests(token: "scripted-token", fetch: fetch)

        // #41: mia asked the reviewer last, after tom did. #42: no request is on the timeline any
        // more, and its author is not who asked. #7: the reviewer was asked through a team.
        #expect(requests.map(\.requester) == ["mia", nil, "sam"])
    }

    @Test("Each review request carries its human review, never its author's, and its unresolved comments",
          .tags(.reviewRequests, .humanReview))
    func eachRequestCarriesItsReview() async throws {
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in .json(Self.recordedAnswer) }

        let requests = try await GitHubAPI.reviewRequests(token: "scripted-token", fetch: fetch)

        // #41: lena is the author, so her reply is no review and tom's comment is. #7: only a bot.
        #expect(requests.map(\.review) == [HumanReview(.commented, by: "tom"), nil, nil])
        #expect(requests.map(\.unresolvedThreads) == [2, 0, 1])
    }

    /// GitHub's answer shape, names changed: a request by name, a draft whose event is gone, a
    /// team's request, and a node of another type, which is skipped.
    private static let recordedAnswer = """
    {"data":{"viewer":{"login":"juka"},"search":{"nodes":[
      {"url":"https://github.com/octo/review/pull/41","title":"Widen the context around a change",
       "isDraft":false,"updatedAt":"2026-05-04T09:30:00Z","author":{"login":"lena"},
       "timelineItems":{"nodes":[
         {"actor":{"login":"tom"},"requestedReviewer":{"__typename":"User","login":"juka"}},
         {"actor":{"login":"tom"},"requestedReviewer":{"__typename":"User","login":"kim"}},
         {"actor":{"login":"mia"},"requestedReviewer":{"__typename":"User","login":"juka"}},
         {"actor":{"login":"sam"},"requestedReviewer":{"__typename":"Team"}}]},
       "latestReviews":{"nodes":[
         {"state":"COMMENTED","author":{"__typename":"User","login":"lena"}},
         {"state":"COMMENTED","author":{"__typename":"User","login":"tom"}}]},
       "reviewThreads":{"nodes":[{"isResolved":false},{"isResolved":true},{"isResolved":false}]}},
      {"url":"https://github.com/octo/review/pull/42","title":"Not offered yet",
       "isDraft":true,"updatedAt":"2026-05-03T09:30:00Z","author":{"login":"lena"},
       "timelineItems":{"nodes":[]}},
      {"url":"https://github.com/octo/tools/pull/7","title":"Asked by the team",
       "isDraft":false,"updatedAt":"2026-05-02T09:30:00Z","author":{"login":"lena"},
       "latestReviews":{"nodes":[{"state":"APPROVED","author":{"__typename":"Bot","login":"renovate"}}]},
       "reviewThreads":{"nodes":[{"isResolved":false}]},
       "timelineItems":{"nodes":[
         {"actor":{"login":"sam"},"requestedReviewer":{"__typename":"Team"}},
         {"actor":{"login":"tom"},"requestedReviewer":{"__typename":"User","login":"kim"}}]}},
      {}
    ]}}}
    """

    @Test("A host that refuses the search refuses it loudly, one level down", .tags(.reviewRequests))
    func aRefusalThrows() async throws {
        let calls = LockIsolated<[GitHubCall]>([])
        let fetch = gitHubTransport(logging: calls) { _ in .failure(401, message: "Bad credentials") }

        await #expect(throws: ReviewError.unauthorized(host: "github.com")) {
            try await GitHubAPI.reviewRequests(token: "stale-token", fetch: fetch)
        }
    }

    @Test("With no token nothing is asked at all", .tags(.reviewRequests))
    func noTokenAsksNothing() async throws {
        let asked = LockIsolated(false)
        let waiting = try waitingReview()

        let requests = await ReviewRequests.reviewRequests(
            token: { nil },
            asking: { _ in
                asked.setValue(true)
                return [waiting]
            }
        )

        #expect(requests == nil)
        #expect(asked.value == false)
    }

    @Test("A keychain that refuses to be read is a chooser with no section, not a broken one",
          .tags(.reviewRequests))
    func anUnreadableKeychainIsNoSection() async throws {
        let waiting = try waitingReview()

        let requests = await ReviewRequests.reviewRequests(
            token: { throw ReviewError.commandFailed(command: "keychain read", status: -25308, message: "") },
            asking: { _ in [waiting] }
        )

        #expect(requests == nil)
    }

    @Test("A host that refuses is a chooser with no section either", .tags(.reviewRequests))
    func aRefusedSearchIsNoSection() async {
        let requests = await ReviewRequests.reviewRequests(
            token: { "a-token" },
            asking: { _ in throw ReviewError.rateLimited(resumesAt: nil) }
        )

        #expect(requests == nil)
    }

    @Test("A token is handed to the search, and what it answers is what the chooser lists",
          .tags(.reviewRequests))
    func aTokenReachesTheSearch() async throws {
        let seen = LockIsolated<String?>(nil)
        let waiting = try waitingReview()

        let requests = await ReviewRequests.reviewRequests(
            token: { "a-token" },
            asking: { token in
                seen.setValue(token)
                return [waiting]
            }
        )

        #expect(seen.value == "a-token")
        #expect(requests == [waiting])
    }

    @Test("A waiting review that is still a draft is listed as one", .tags(.pullRequestStateColour))
    func aDraftIsListedAsADraft() async throws {
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in .json(Self.recordedAnswer) }

        let requests = try await GitHubAPI.reviewRequests(token: "scripted-token", fetch: fetch)

        // The search is `is:open`, so this is the only thing the decode has left to say about a
        // waiting row — turning it into `.draft`/`.open` is `ReviewUI`'s own `content`, covered by
        // `ReviewRequestContentTests` there.
        #expect(requests.map(\.isDraft) == [false, true, false])
    }

    @Test("Every row the host answers about carries its facts, and the rest are left alone",
          .tags(.pullRequestStateColour))
    func rowStatesAreReadPerRow() async throws {
        let merged = try gitHubLocator().webURL
        let unanswered = try #require(URL(string: "https://github.com/octo/review/pull/42"))
        let notAPullRequest = try #require(URL(string: "file:///demo/CodeReview"))
        let facts = PullRequestFacts(
            title: "Widen the context around a change",
            body: "",
            author: "octo",
            baseBranch: "main",
            headBranch: "widen-context",
            state: .merged
        )

        let states = await ReviewRequests.states(
            of: [merged, unanswered, notAPullRequest],
            token: { "a-token" },
            asking: { locators, _ in locators.map { $0.number == 41 ? facts : nil } }
        )

        // A row the host had nothing to say about and one that addresses no pull request at all
        // are the same to the chooser: absent from the answer, and so left exactly as they were.
        #expect(states == [merged: facts])
    }

    @Test("Every row is asked about in one batched call, not one after another",
          .tags(.pullRequestStateColour))
    func allRowsAreAskedAtOnce() async throws {
        let first = try gitHubLocator().webURL
        let second = try #require(URL(string: "https://github.com/octo/review/pull/42"))
        let calls = LockIsolated<[[Int]]>([])

        _ = await ReviewRequests.states(
            of: [first, second],
            token: { "a-token" },
            asking: { locators, _ in
                calls.withValue { $0.append(locators.map(\.number)) }
                return locators.map { _ in nil }
            }
        )

        #expect(calls.value == [[41, 42]])
    }

    @Test("A refused batch colours no row at all", .tags(.pullRequestStateColour))
    func aRefusedBatchColoursNothing() async throws {
        let states = await ReviewRequests.states(
            of: [try gitHubLocator().webURL],
            token: { "a-token" },
            asking: { _, _ in throw ReviewError.rateLimited(resumesAt: nil) }
        )

        #expect(states.isEmpty)
    }

    @Test("With no token no row is asked about at all", .tags(.pullRequestStateColour))
    func noTokenColoursNothing() async throws {
        let asked = LockIsolated(false)

        let states = await ReviewRequests.states(
            of: [try gitHubLocator().webURL],
            token: { nil },
            asking: { _, _ in
                asked.setValue(true)
                return []
            }
        )

        #expect(states.isEmpty)
        #expect(asked.value == false)
    }

    // MARK: - The facts behind one offer (issue #101)

    @Test("What the offer card says comes from the host, read once", .tags(.clipboardSuggestion))
    func theOfferReadsOnePullRequest() async throws {
        let asked = LockIsolated<[Int]>([])
        let answer = try #require(await ReviewRequests.facts(
            of: try gitHubLocator().webURL,
            token: { "a-token" },
            asking: { locator, _ in
                asked.withValue { $0.append(locator.number) }
                return PullRequestFacts(
                    title: "Widen the context around a change",
                    body: "",
                    author: "octo",
                    baseBranch: "main",
                    headBranch: "widen-context",
                    state: .open
                )
            }
        ))

        #expect(asked.value == [41])
        #expect(answer.title == "Widen the context around a change")
        #expect(answer.state == .open)
    }

    @Test("Every refusal is the same address-only card", .tags(.clipboardSuggestion))
    func aRefusedOfferIsNoFactsAtAll() async throws {
        let pullRequest = try gitHubLocator().webURL
        let asked = LockIsolated(false)

        // No token: nothing is asked at all, exactly as with the chooser's own rows.
        let unauthenticated = await ReviewRequests.facts(
            of: pullRequest,
            token: { nil },
            asking: { _, _ in
                asked.setValue(true)
                return nil
            }
        )
        // A host that refuses, and one that answers with nothing, are the same to the card.
        let refused = await ReviewRequests.facts(
            of: pullRequest,
            token: { "a-token" },
            asking: { _, _ in throw ReviewError.rateLimited(resumesAt: nil) }
        )
        let silent = await ReviewRequests.facts(of: pullRequest, token: { "a-token" }, asking: { _, _ in nil })
        // And an address that is not a pull request never reaches the host either.
        let notAPullRequest = await ReviewRequests.facts(
            of: try #require(URL(string: "https://github.com/octo/review/issues/7")),
            token: { "a-token" },
            asking: { _, _ in
                asked.setValue(true)
                return nil
            }
        )

        #expect(asked.value == false)
        #expect(unauthenticated == nil)
        #expect(refused == nil)
        #expect(silent == nil)
        #expect(notAPullRequest == nil)
    }
}

/// The one waiting review the scripted tests hand around, addressed the way the app addresses one —
/// through a locator, so a fixture cannot name a pull request the app would refuse to open.
func waitingReview(
    title: String = "Widen the context around a change",
    updated: Date = Date(timeIntervalSince1970: 1_777_887_000)
) throws -> ReviewRequest {
    ReviewRequest(url: try gitHubLocator().webURL, title: title, updated: updated)
}
