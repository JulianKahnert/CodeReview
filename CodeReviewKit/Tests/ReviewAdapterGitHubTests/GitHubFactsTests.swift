import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// What the pull request says about itself, scripted end to end: the REST half that rides the read
/// resolving the diff, the GraphQL half beside it, and what each of them looks like when the other
/// is missing (ADR-006).
@Suite("Pull request facts")
struct GitHubFactsTests {
    @Test("A read carries the pull request's own facts, both halves at once", .tags(.pullRequestInfo))
    func aReadCarriesTheFacts() async throws {
        let host = try factsHost(
            pullRequest: GitHubFixtures.pullRequest(
                title: "Surface pull-request facts",
                body: "The description, as the host sends it.",
                author: "octocat",
                headRef: "issue-80-facts",
                baseRef: "develop"
            ),
            signals: GitHubFixtures.signals(reviewDecision: "APPROVED", mergeStateStatus: "BLOCKED", checks: "FAILURE")
        )

        let facts = try #require(await changeSet(from: host).pullRequest)

        #expect(facts.title == "Surface pull-request facts")
        #expect(facts.body == "The description, as the host sends it.")
        #expect(facts.author == "octocat")
        #expect(facts.headBranch == "issue-80-facts")
        #expect(facts.baseBranch == "develop")
        #expect(facts.state == .open)
        #expect(facts.hasConflicts == false)
        #expect(facts.signals == PullRequestFacts.Signals(
            reviewDecision: .approved,
            mergeState: .blocked,
            checks: .failing
        ))
    }

    @Test("The REST facts name the head commit the read saw", .tags(.pullRequestInfo))
    func aReadCarriesTheHeadCommit() async throws {
        let host = try factsHost(pullRequest: GitHubFixtures.pullRequest(head: "c0ffee1234"))

        #expect(try await changeSet(from: host).pullRequest?.headCommit == "c0ffee1234")
    }

    @Test(
        "Merged outranks closed, and a draft is an open pull request that has not been offered",
        arguments: [
            (GitHubFixtures.pullRequest(), PullRequestFacts.State.open),
            (GitHubFixtures.pullRequest(draft: true), .draft),
            (GitHubFixtures.pullRequest(state: "closed", merged: true), .merged),
            (GitHubFixtures.pullRequest(state: "closed", draft: true, merged: true), .merged),
            (GitHubFixtures.pullRequest(state: "closed"), .closed)
        ]
    )
    func theFourStates(pullRequest: String, expected: PullRequestFacts.State) async throws {
        let host = try factsHost(pullRequest: pullRequest)

        #expect(try await changeSet(from: host).pullRequest?.state == expected)
    }

    @Test("Mergeability the host has not computed yet is not the claim that there are no conflicts")
    func mergeabilityIsTriState() async throws {
        let computing = try factsHost(pullRequest: GitHubFixtures.pullRequest(mergeable: nil))
        let conflicted = try factsHost(pullRequest: GitHubFixtures.pullRequest(mergeable: false))

        #expect(try await changeSet(from: computing).pullRequest?.hasConflicts == nil)
        #expect(try await changeSet(from: conflicted).pullRequest?.hasConflicts == true)
    }

    @Test("A description the host sent as null is an empty one, not a missing read")
    func anAbsentBodyIsEmpty() async throws {
        let host = try factsHost(pullRequest: GitHubFixtures.pullRequest(body: nil, author: nil))

        let facts = try #require(await changeSet(from: host).pullRequest)
        #expect(facts.body.isEmpty)
        #expect(facts.author.isEmpty)
    }

    @Test("Auto-merge carries the merge it is armed with, and its absence is the answer 'off'")
    func autoMergeCarriesItsMethod() async throws {
        let armed = try factsHost(pullRequest: GitHubFixtures.pullRequest(autoMergeMethod: "squash"))
        let off = try factsHost(pullRequest: GitHubFixtures.pullRequest())

        #expect(try await changeSet(from: armed).pullRequest?.autoMerge == PullRequestFacts.AutoMerge(method: .squash))
        #expect(try await changeSet(from: off).pullRequest?.autoMerge == nil)
    }

    @Test("Labels decode with their name and colour, in the host's own order", .tags(.pullRequestLabels))
    func labelsDecodeInTheHostsOrder() async throws {
        let host = try factsHost(
            pullRequest: GitHubFixtures.pullRequest(labels: [("bug", "d73a4a"), ("seam", "fef2c0")])
        )

        let facts = try #require(await changeSet(from: host).pullRequest)
        #expect(facts.labels == [
            PullRequestFacts.Label(name: "bug", color: "d73a4a"),
            PullRequestFacts.Label(name: "seam", color: "fef2c0")
        ])
    }

    @Test(
        "An empty labels array and an absent labels key both read as no labels",
        .tags(.pullRequestLabels),
        arguments: [GitHubFixtures.pullRequest(labels: []), GitHubFixtures.pullRequest()]
    )
    func noLabelsIsEmptyEitherWay(pullRequest: String) async throws {
        let host = try factsHost(pullRequest: pullRequest)

        #expect(try await changeSet(from: host).pullRequest?.labels == [])
    }

    @Test("A signals read that failed leaves the REST facts standing and no signals at all")
    func aRefusedSignalsQueryLeavesTheRestHalf() async throws {
        let host = try refusingSignals(.graphQLError("Something went wrong"))

        let facts = try #require(await changeSet(from: host).pullRequest)
        // Absent, not "nothing is blocking and nobody has approved" — the one distinction a
        // status card must never blur (ADR-006).
        #expect(facts.signals == nil)
        #expect(facts.title == "Still readable")
    }

    @Test("A spent GraphQL window costs the card its signals and the review nothing else")
    func aSpentGraphQLWindowStillReads() async throws {
        let host = try refusingSignals(.graphQLError("API rate limit exceeded", type: "RATE_LIMITED"))

        // The read degrades rather than refusing: REST and GraphQL are billed from separate
        // budgets, so a spent one must not take the diff with it (ADR-006).
        let changes = try await changeSet(from: host)
        #expect(changes.pullRequest?.signals == nil)
        #expect(changes.notice == nil)
    }

    @Test("The preview header rides the signals query and nothing else", .tags(.pullRequestInfo))
    func onlyTheSignalsQueryAsksForThePreview() async throws {
        let host = try factsHost(pullRequest: GitHubFixtures.pullRequest())

        // `.sinceLastReview` is what makes the node query run beside the signals one, so this case
        // sees both — the whole point of the split is that only one of them is preview-gated.
        _ = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: GitHubPullRequest.hostContext,
            range: .sinceLastReview,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        let graphQL = host.calls.value.filter { $0.path.contains("/graphql") }
        let preview = graphQL.filter { $0.headers["Accept"] == GitHubAPI.mergeInfoPreview }
        #expect(preview.count == 1)
        #expect(preview.first?.names("mergeStateStatus") == true)
        // The query every mutation and the incremental baseline depend on asks for no preview at
        // all, so a preview GitHub retires cannot take them down (ADR-006).
        let node = try #require(graphQL.first { $0.names("viewerLatestReview") })
        #expect(node.headers["Accept"] == "application/vnd.github+json")
        #expect(node.names("mergeStateStatus") == false)
    }

    @Test("A working tree answers with no facts at all")
    func aWorkingTreeHasNone() {
        #expect(ChangeSet(files: []).pullRequest == nil)
    }

    // MARK: - Fixtures

    /// The whole read scripted around one pull request answer and one node answer: the file list is
    /// empty because these cases are about the facts beside it, not about the diff.
    private func factsHost(
        pullRequest: String,
        signals: String = GitHubFixtures.signals()
    ) throws -> GitHubHost {
        try gitHubHost { call in
            if call.path.contains("/files") { return .json(GitHubFixtures.list([])) }
            if call.path.contains("/graphql") {
                if call.body.contains("viewerViewedState") { return .graphQL(GitHubFixtures.viewedStates([])) }
                if call.body.contains("reviewThreads") { return .graphQL(GitHubFixtures.reviewThreads([])) }
                if call.body.contains("mergeStateStatus") { return .graphQL(signals) }
                return .graphQL(GitHubFixtures.node())
            }
            return .json(pullRequest)
        }
    }

    /// Every part of the read healthy but the signals query, which answers `refusal`.
    private func refusingSignals(_ refusal: GitHubAnswer) throws -> GitHubHost {
        try gitHubHost { call in
            if call.path.contains("/files") { return .json(GitHubFixtures.list([])) }
            if call.path.contains("/graphql") {
                if call.body.contains("viewerViewedState") { return .graphQL(GitHubFixtures.viewedStates([])) }
                if call.body.contains("reviewThreads") { return .graphQL(GitHubFixtures.reviewThreads([])) }
                return refusal
            }
            // No changed files at all, so the only thing the answer could admit to is the signals.
            return .json(GitHubFixtures.pullRequest(changedFiles: 0, title: "Still readable"))
        }
    }

    private func changeSet(from host: GitHubHost) async throws -> ChangeSet {
        try await GitHubPullRequest.changeSet(
            from: host.api,
            context: GitHubPullRequest.hostContext,
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )
    }
}
