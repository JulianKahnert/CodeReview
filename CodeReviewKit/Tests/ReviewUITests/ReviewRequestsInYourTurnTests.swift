import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewUI

/// The review requests the reviewer has not answered, as *Your Turn* lists them after the
/// reviewer's own pull requests: who asked, how old, which owner, and what a row does.
@Suite("Review requests in Your Turn", .dependencies)
@MainActor
struct ReviewRequestsInYourTurnTests {
    @Test("Review requests follow the reviewer's own pull requests in Your Turn, each naming who asked",
          .tags(.reviewRequests))
    func requestsFollowOwnPullRequests() async throws {
        let store = try await appearedChooser(
            own: [try own(1, "Mine to fix", hasConflicts: true), try own(2, "Mine to wait on")],
            requests: [
                try request(41, "Asked by mia", requester: "mia", updated: utcDate("2026-10-27T18:00:00Z")),
                try request(42, "Asked by nobody known", requester: nil, updated: utcDate("2026-10-28T08:00:00Z"))
            ]
        )

        #expect(store.state.yourTurn.map(\.row.title) == ["Mine to fix", "Asked by mia", "Asked by nobody known"])
        #expect(store.state.yourTurn.dropFirst().map(\.row.detail) == [.reviewRequested(requester: "mia"), .reviewRequested(requester: nil)])
        // Calendar days, as the reviewer's own rows count them: yesterday evening reads as one.
        #expect(store.state.yourTurn.dropFirst().map(\.row.ageInDays) == [1, 0])
        #expect(store.state.waiting.map(\.row.title) == ["Mine to wait on"])
    }

    @Test("A review request carries the review column too, so it lines up down Your Turn",
          .tags(.reviewRequests, .humanReview))
    func requestsCarryTheReviewColumn() async throws {
        let store = try await appearedChooser(own: [], requests: [
            try request(41, "Reviewed", requester: "mia", review: HumanReview(.approved, by: "tom"), unresolvedThreads: 1),
            try request(42, "Unreviewed", requester: "mia")
        ])

        #expect(store.state.yourTurn.map(\.row.review) == [
            ChooserReviewColumn(verdict: .approved, unresolvedThreads: 1),
            ChooserReviewColumn(verdict: nil, unresolvedThreads: 0)
        ])
    }

    @Test("Review requests alone still make a Your Turn group", .tags(.reviewRequests))
    func requestsAloneMakeTheGroup() async throws {
        let store = try await appearedChooser(own: [], requests: [try request(41, "Asked by mia", requester: "mia")])

        #expect(store.state.yourTurn.map(\.row.title) == ["Asked by mia"])
        #expect(store.state.showsYourTurnGroup)
    }

    @Test("j and k walk Your Turn's review requests before Waiting and Recent", .tags(.chooserKeys))
    func selectionsKeepTheListedOrder() async throws {
        let recent = recorded(URL(filePath: "/demo/repo", directoryHint: .isDirectory))
        let mine = try own(1, "Mine to fix", hasConflicts: true)
        let waiting = try own(2, "Mine to wait on")
        let asked = try request(41, "Asked by mia", requester: "mia")
        let store = try await appearedChooser(own: [mine, waiting], requests: [asked], recents: [recent])

        #expect(store.state.chooserSelections == [
            .ownPullRequest(mine.url), .request(asked.url), .ownPullRequest(waiting.url), .recent(recent.id)
        ])
    }

    @Test("The owner filter applies to the review requests in Your Turn", .tags(.ownerFilter))
    func theOwnerFilterAppliesToRequests() async throws {
        let store = try await appearedChooser(
            own: [try own(1, "Mine at octo", hasConflicts: true)],
            requests: [try request(41, "Asked at apple", owner: "apple", requester: "mia")]
        )

        await store.send(.ownerSelected("apple")) { $0.$selectedOwner.withLock { $0 = "apple" } }
        #expect(store.state.yourTurn.map(\.row.title) == ["Asked at apple"])

        await store.send(.ownerSelected("octo")) { $0.$selectedOwner.withLock { $0 = "octo" } }
        #expect(store.state.yourTurn.map(\.row.title) == ["Mine at octo"])
    }

    @Test("A review request opened from Your Turn goes through the pull-request door", .tags(.reviewRequests))
    func openingFromYourTurnUsesTheDoor() async throws {
        let asked = try request(41, "Asked by mia", requester: "mia")
        let store = try await appearedChooser(own: [], requests: [asked])
        let row = try #require(store.state.yourTurn.first)

        await store.send(.chooserRowOpened(row.selection))
        await store.receive(\.pullRequestOpened)
        await store.receive(\.delegate.openPullRequest, asked.url)
    }

    // MARK: - Fixtures

    private func appearedChooser(
        own: [OwnPullRequest],
        requests: [ReviewRequest],
        recents: [RecentReview] = []
    ) async throws -> TestStoreOf<LaunchFeature> {
        emptyTheChooser(with: recents)
        let now = try utcDate("2026-10-28T12:00:00Z")
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { requests }
            $0.reviewRequests.ownPullRequests = { own }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { "token" }
            $0.date = .constant(now)
            $0.calendar = utcCalendar
        }
        // Asserted through the groups the state resolves, not by restating the answers.
        store.exhaustivity = .off(showSkippedAssertions: false)
        await store.send(.chooserAppeared)
        await store.skipReceivedActions(strict: false)
        return store
    }
}

/// One review request on `owner/review#number`, updated at the chooser's own noon unless told otherwise.
private func request(
    _ number: Int,
    _ title: String,
    owner: String = "octo",
    requester: String?,
    updated: Date = Date(timeIntervalSince1970: 1_793_188_800),
    review: HumanReview? = nil,
    unresolvedThreads: Int = 0
) throws -> ReviewRequest {
    let locator = try #require(PullRequestLocator(owner: owner, repository: "review", number: number))
    return ReviewRequest(
        url: locator.webURL,
        title: title,
        updated: updated,
        requester: requester,
        review: review,
        unresolvedThreads: unresolvedThreads
    )
}

private let utcCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
}()

private func utcDate(_ string: String) throws -> Date {
    try #require(try? Date(string, strategy: .iso8601))
}
