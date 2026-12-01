import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewUI

/// The chooser's owner pop-up: which owners it offers, what each choice leaves in **Your Turn**
/// and **Recent**, and that the choice is one for the whole app.
@Suite("Chooser owner filter", .dependencies)
@MainActor
struct ChooserOwnerFilterTests {
    @Test("The pop-up lists every owner in the chooser's data, sorted", .tags(.ownerFilter))
    func thePopUpListsEveryOwner() async throws {
        let store = try await appearedChooser()

        #expect(store.state.owners == ["apple", "JulianKahnert", "octo"])
    }

    @Test("Choosing an owner filters Your Turn and Recent, and All shows everything again", .tags(.ownerFilter))
    func anOwnerFiltersBothGroups() async throws {
        let store = try await appearedChooser()

        await store.send(.ownerSelected("octo")) { $0.$selectedOwner.withLock { $0 = "octo" } }
        #expect(store.state.reviewRequestRows.map(\.row.label) == ["review#41"])
        #expect(store.state.recentContents.map(\.row.label) == ["swift-tools#8"])

        await store.send(.ownerSelected(nil)) { $0.$selectedOwner.withLock { $0 = nil } }
        #expect(store.state.reviewRequestRows.map(\.row.label) == ["review#41", "swift#7"])
        #expect(store.state.recentContents.map(\.row.label) == ["CodeReview", "scratch", "swift-tools#8"])
    }

    @Test("A working tree with no GitHub remote is listed only under All", .tags(.ownerFilter))
    func aWorkingTreeWithoutARemoteHasNoOwner() async throws {
        let store = try await appearedChooser()

        await store.send(.ownerSelected("JulianKahnert")) { $0.$selectedOwner.withLock { $0 = "JulianKahnert" } }
        // The tree with a GitHub `origin` is its owner's; the one without is nobody's.
        #expect(store.state.recentContents.map(\.row.label) == ["CodeReview"])
        #expect(store.state.reviewRequestRows.isEmpty)
    }

    @Test("Choosing an owner in one window changes every other chooser at once", .tags(.ownerFilter))
    func theChoiceIsSharedLive() async throws {
        let first = try await appearedChooser()
        let second = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await first.send(.ownerSelected("apple")) { $0.$selectedOwner.withLock { $0 = "apple" } }

        #expect(second.state.selectedOwner == "apple")
    }

    @Test("The chosen owner is there again after a relaunch", .tags(.ownerFilter))
    func theChoiceSurvivesARelaunch() {
        @Shared(.appStorage(LaunchFeature.selectedOwnerKey)) var stored: String?
        $stored.withLock { $0 = "octo" }

        let relaunched = LaunchFeature.State()

        #expect(relaunched.selectedOwner == "octo")
        // Listed even before the data that names it has arrived, so the pop-up never shows a blank.
        #expect(relaunched.owners == ["octo"])
    }

    /// A chooser that has appeared over two review requests, a recent pull request and two
    /// working trees — one whose `origin` is on GitHub, one with no GitHub remote at all.
    private func appearedChooser() async throws -> TestStoreOf<LaunchFeature> {
        let octo = try waitingReview()
        let apple = ReviewRequest(
            url: try #require(URL(string: "https://github.com/apple/swift/pull/7")),
            title: "Speed up the type checker",
            updated: octo.updated
        )
        let recentPullRequest = try #require(PullRequestLocator(owner: "octo", repository: "swift-tools", number: 8))
        let owned = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let unowned = URL(filePath: "/demo/scratch", directoryHint: .isDirectory)
        let ownedRow = recorded(owned)
        let unownedRow = recorded(unowned)
        emptyTheChooser(with: [ownedRow, unownedRow, .pullRequest(recentPullRequest, at: openedAt)])
        let ownedGrant = try #require(ownedRow.workingTreeGrantForTesting)

        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.workingTreeGrants.gitHubOwner = { $0 == ownedGrant ? "JulianKahnert" : nil }
            $0.reviewRequests.reviewRequests = { [octo, apple] }
            $0.answerOnTheDay(of: octo)
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { "token" }
        }
        await store.send(.chooserAppeared)
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([octo.dated(), apple.dated()]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }
        await store.receive(\.workingTreeOwnersResponse) { $0.workingTreeOwners = [ownedGrant: "JulianKahnert"] }
        await store.receive(\.pullRequestStatesResponse)
        return store
    }
}

extension ChooserOwnerFilterTests {
    @Test("Looking up a working tree's owner never delays Your Turn and Waiting", .tags(.ownerFilter))
    func theOwnerLookupDoesNotDelayTheGroups() async throws {
        let row = recorded(URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory))
        emptyTheChooser(with: [row])
        let grant = try #require(row.workingTreeGrantForTesting)
        let lookup = AsyncStream<Never>.makeStream()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.workingTreeGrants.gitHubOwner = { _ in
                for await _ in lookup.stream {}
                return "JulianKahnert"
            }
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { "token" }
        }
        store.exhaustivity = .off(showSkippedAssertions: false)

        await store.send(.chooserAppeared)
        await store.receive(\.reviewRequestsResponse)
        await store.receive(\.ownPullRequestsResponse)
        lookup.continuation.finish()
        await store.receive(\.workingTreeOwnersResponse) { $0.workingTreeOwners = [grant: "JulianKahnert"] }
    }
}

extension RecentReview {
    fileprivate var workingTreeGrantForTesting: GrantID? {
        guard case let .workingTree(grant) = ref else { return nil }
        return grant
    }
}
