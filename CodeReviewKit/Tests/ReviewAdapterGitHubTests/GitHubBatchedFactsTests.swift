import ConcurrencyExtras
import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// `GitHubAPI.facts(for:)`: the recent-reviews list's rows, batched into one GraphQL request rather
/// than one REST call per row (issue-based follow-up to `ReviewRequests.states`).
@Suite("Batched pull request facts")
struct GitHubBatchedFactsTests {
    @Test("Every locator rides in one POST, not one per locator", .tags(.pullRequestStateColour))
    func oneRequestCarriesEveryLocator() async throws {
        let calls = LockIsolated<[GitHubCall]>([])
        let second = try #require(PullRequestLocator(owner: "octo", repository: "widget", number: 7))
        let fetch = gitHubTransport(logging: calls) { _ in
            .graphQL(GitHubFixtures.batchedPullRequests([
                GitHubFixtures.batchedPullRequest(),
                GitHubFixtures.batchedPullRequest()
            ]))
        }

        _ = try await GitHubAPI.facts(for: [try gitHubLocator(), second], token: "scripted-token", fetch: fetch)

        #expect(calls.value.count == 1)
        let call = try #require(calls.value.first)
        #expect(call.path == "/graphql")
        #expect(call.names("$owner0: String!"))
        #expect(call.names("$owner1: String!"))
        #expect(call.body.contains("\"owner0\":\"octo\""))
        #expect(call.body.contains("\"owner1\":\"octo\""))
        #expect(call.body.contains("\"name1\":\"widget\""))
        #expect(call.body.contains("\"number1\":7"))
    }

    @Test("Every field the host answers becomes the same facts REST would have carried",
          .tags(.pullRequestInfo))
    func fieldsMapToFacts() async throws {
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in
            .graphQL(GitHubFixtures.batchedPullRequests([
                GitHubFixtures.batchedPullRequest(
                    title: "Batch the recent-reviews read",
                    body: "One POST instead of one per row.",
                    author: "octocat",
                    baseRef: "develop",
                    headRef: "batch-facts",
                    state: "OPEN",
                    mergeable: "CONFLICTING",
                    autoMergeMethod: "SQUASH",
                    labels: [("bug", "d73a4a")]
                )
            ]))
        }

        let facts = try await GitHubAPI.facts(for: [try gitHubLocator()], token: "scripted-token", fetch: fetch)

        let only = try #require(facts[0])
        #expect(only.title == "Batch the recent-reviews read")
        #expect(only.body == "One POST instead of one per row.")
        #expect(only.author == "octocat")
        #expect(only.baseBranch == "develop")
        #expect(only.headBranch == "batch-facts")
        #expect(only.state == .open)
        #expect(only.hasConflicts == true)
        #expect(only.autoMerge == PullRequestFacts.AutoMerge(method: .squash))
        #expect(only.labels == [PullRequestFacts.Label(name: "bug", color: "d73a4a")])
        // The chooser's batch does not ask for the head commit, so the facts say they do not know it.
        #expect(only.headCommit == nil)
    }

    @Test(
        "GraphQL's own state already tells merged and closed apart",
        .tags(.pullRequestStateColour),
        arguments: [
            (state: "OPEN", draft: false, expected: PullRequestFacts.State.open),
            (state: "OPEN", draft: true, expected: .draft),
            (state: "CLOSED", draft: false, expected: .closed),
            (state: "MERGED", draft: false, expected: .merged)
        ]
    )
    func stateVariantsMap(state: String, draft: Bool, expected: PullRequestFacts.State) async throws {
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in
            .graphQL(GitHubFixtures.batchedPullRequests([
                GitHubFixtures.batchedPullRequest(state: state, isDraft: draft)
            ]))
        }

        let facts = try await GitHubAPI.facts(for: [try gitHubLocator()], token: "scripted-token", fetch: fetch)

        #expect(try #require(facts[0]).state == expected)
    }

    @Test("Mergeability the host has not computed yet is not the claim that there are no conflicts",
          .tags(.pullRequestStateColour))
    func mergeableIsTriState() async throws {
        let computingFetch = gitHubTransport(logging: LockIsolated([])) { _ in
            .graphQL(GitHubFixtures.batchedPullRequests([GitHubFixtures.batchedPullRequest(mergeable: "UNKNOWN")]))
        }
        let mergeableFetch = gitHubTransport(logging: LockIsolated([])) { _ in
            .graphQL(GitHubFixtures.batchedPullRequests([GitHubFixtures.batchedPullRequest(mergeable: "MERGEABLE")]))
        }

        let computing = try await GitHubAPI.facts(for: [try gitHubLocator()], token: "scripted-token", fetch: computingFetch)
        let mergeable = try await GitHubAPI.facts(for: [try gitHubLocator()], token: "scripted-token", fetch: mergeableFetch)

        #expect(try #require(computing[0]).hasConflicts == nil)
        #expect(try #require(mergeable[0]).hasConflicts == false)
    }

    @Test("A row the host could not resolve is nil, and the rows around it still map",
          .tags(.pullRequestStateColour))
    func anUnresolvedRowIsNilAmongItsNeighbours() async throws {
        let second = try #require(PullRequestLocator(owner: "octo", repository: "gone", number: 9))
        let third = try #require(PullRequestLocator(owner: "octo", repository: "widget", number: 3))
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in
            .graphQL(GitHubFixtures.batchedPullRequests([
                GitHubFixtures.batchedPullRequest(title: "First"),
                nil,
                GitHubFixtures.batchedPullRequest(title: "Third")
            ]))
        }

        let facts = try await GitHubAPI.facts(
            for: [try gitHubLocator(), second, third],
            token: "scripted-token",
            fetch: fetch
        )

        #expect(facts.map { $0?.title } == ["First", nil, "Third"])
    }

    @Test("An author whose account is gone reads as an empty one, not a missing row",
          .tags(.pullRequestStateColour))
    func aGoneAuthorIsAnEmptyOne() async throws {
        let fetch = gitHubTransport(logging: LockIsolated([])) { _ in
            .graphQL(GitHubFixtures.batchedPullRequests([GitHubFixtures.batchedPullRequest(author: nil)]))
        }

        let facts = try await GitHubAPI.facts(for: [try gitHubLocator()], token: "scripted-token", fetch: fetch)

        #expect(try #require(facts[0]).author.isEmpty)
    }

    @Test("No locators is no request at all", .tags(.pullRequestStateColour))
    func noLocatorsAsksNothing() async throws {
        let calls = LockIsolated<[GitHubCall]>([])
        let fetch = gitHubTransport(logging: calls) { _ in .graphQL("{}") }

        let facts = try await GitHubAPI.facts(for: [], token: "scripted-token", fetch: fetch)

        #expect(facts.isEmpty)
        #expect(calls.value.isEmpty)
    }
}
