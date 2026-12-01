import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewUI

/// The reviewer's own open pull requests in the chooser: which of *Your Turn* and *Waiting* each
/// lands in, why, how old it reads, and what a row does.
@Suite("Own pull requests in the chooser", .dependencies)
@MainActor
struct OwnPullRequestsFeatureTests {
    // MARK: - Your Turn or Waiting

    @Test("A reason to act puts a pull request in Your Turn, a reason to wait in Waiting",
          .tags(.ownPullRequests), arguments: Rule.all)
    func eachRuleDecidesTheGroup(rule: Rule) async throws {
        let store = try await appearedChooser(own: [rule.make(rule.name)])

        #expect(store.state.yourTurn.map(\.row.title) == (rule.isYourTurn ? [rule.name] : []))
        #expect(store.state.waiting.map(\.row.title) == (rule.isYourTurn ? [] : [rule.name]))
    }

    @Test("Your Turn sorts by review urgency, drafts last; Waiting keeps the host's order",
          .tags(.ownPullRequests, .humanReview))
    func yourTurnPutsDraftsLast() async throws {
        let store = try await appearedChooser(own: [
            try own(1, "Draft", isDraft: true),
            try own(7, "Commented", review: .init(.commented, by: "mia")),
            try own(2, "Changes requested", review: .init(.changesRequested, by: "lena")),
            try own(3, "No reviewer", hasRequestedReviewer: false),
            try own(4, "Approved", review: .init(.approved, by: "lena")),
            try own(5, "Awaiting review"),
            try own(6, "Auto-merge", autoMerge: true)
        ])

        #expect(store.state.yourTurn.map(\.row.title) == ["Changes requested", "Approved", "Commented", "No reviewer", "Draft"])
        #expect(store.state.waiting.map(\.row.title) == ["Awaiting review", "Auto-merge"])
    }

    // MARK: - What a row says

    @Test("A row says why it is in its group, in the documented order", .tags(.ownPullRequests))
    func reasonsComeInOrder() async throws {
        let store = try await appearedChooser(own: [
            try own(
                1,
                "Everything at once",
                isDraft: true,
                hasConflicts: true,
                isBehindBase: true,
                checks: .failing(check: "RuleTests")
            ),
            try own(2, "Merging itself", checks: .running, autoMerge: true),
            try own(3, "Nobody asked", base: "develop", hasConflicts: true, hasRequestedReviewer: false),
            try own(4, "Ready", review: .init(.approved, by: "lena")),
            try own(5, "Approved but red", checks: .failing(check: "Tests"), review: .init(.approved, by: "lena")),
            try own(6, "Commented", hasRequestedReviewer: false, review: .init(.commented, by: "mia")),
            try own(7, "Approved and merging itself", autoMerge: true, review: .init(.approved, by: "tom"))
        ])

        #expect(store.state.yourTurn.map(\.row.detail) == [
            .reasons([.readyToMerge, .reviewBy("lena")]),
            .reasons([.checksFailing(check: "Tests"), .reviewBy("lena")]),
            .reasons([.reviewBy("mia")]),
            .reasons([.conflict(base: "develop"), .noReviewer]),
            // A draft is not offered for review yet, so nothing about reviewing it is said.
            .reasons([.draft, .conflict(base: "main"), .checksFailing(check: "RuleTests"), .behind(base: "main")])
        ])
        #expect(store.state.waiting.map(\.row.detail) == [
            .reasons([.checksRunning, .autoMerge, .awaitingReview]),
            .reasons([.autoMerge, .reviewBy("tom")])
        ])
    }

    @Test("An unresolved comment keeps an approved pull request from reading Ready to merge", .tags(.ownPullRequests))
    func anUnresolvedCommentIsNotReadyToMerge() async throws {
        let store = try await appearedChooser(own: [
            try own(1, "Approved with a comment open", review: .init(.approved, by: "lena"), unresolvedThreads: 1)
        ])

        #expect(store.state.yourTurn.map(\.row.detail) == [.reasons([.reviewBy("lena")])])
    }

    @Test("A row's review column shows the human review and the unresolved comments", .tags(.humanReview))
    func theReviewColumnShowsTheHumanReview() async throws {
        let store = try await appearedChooser(own: [
            try own(1, "Changes requested", review: .init(.changesRequested, by: "tom"), unresolvedThreads: 2),
            try own(2, "Unreviewed")
        ])

        #expect(store.state.yourTurn.map(\.row.review) == [ChooserReviewColumn(verdict: .changesRequested, unresolvedThreads: 2)])
        #expect(store.state.waiting.map(\.row.review) == [ChooserReviewColumn(verdict: nil, unresolvedThreads: 0)])
    }

    @Test("The review column reads as the manual words it", .tags(.humanReview))
    func theReviewColumnIsWorded() {
        #expect([.changesRequested, .approved, .commented, nil].map(ChooserReviewCell.wording(_:)) == [
            "Changes requested", "Approved", "Commented", "No review"
        ])
        #expect([1, 2].map(ChooserReviewCell.unresolved(_:)) == ["1 unresolved comment", "2 unresolved comments"])
    }

    @Test("Each reason and each age reads as the manual words it", .tags(.ownPullRequests))
    func reasonsAndAgesAreWorded() {
        let reasons: [ChooserReason] = [
            .draft, .conflict(base: "main"), .checksFailing(check: "RuleTests"), .checksFailing(check: nil),
            .checksRunning, .behind(base: "main"), .autoMerge, .readyToMerge, .reviewBy("lena"), .noReviewer,
            .awaitingReview
        ]

        #expect(ChooserRow.wording(.reasons(reasons)) == """
        Draft · Conflicts with main · CI failing: RuleTests · CI failing · CI running · Behind main · \
        Auto-merge on · Ready to merge · Review by lena · No reviewer requested · Awaiting review
        """)
        #expect([0, 1, 2, 12].map(ChooserRow.age(inDays:)) == ["today", "yesterday", "2 days", "12 days"])
    }

    @Test("A row's age is counted in calendar days, not in 24-hour spans", .tags(.ownPullRequests))
    func ageIsInCalendarDays() async throws {
        // Wednesday 09:00; the pull requests last moved Monday 15:00, Tuesday 23:59 and Wednesday 08:00.
        let now = try utcDate("2026-10-28T09:00:00Z")
        let store = try await appearedChooser(own: [
            try own(1, "Monday", updated: utcDate("2026-10-26T15:00:00Z")),
            try own(2, "Tuesday", updated: utcDate("2026-10-27T23:59:00Z")),
            try own(3, "Wednesday", updated: utcDate("2026-10-28T08:00:00Z"))
        ], now: now)

        #expect(store.state.waiting.map(\.row.ageInDays) == [2, 1, 0])
    }

    @Test("A row is its pull request's repo#n, title and open or draft bar", .tags(.ownPullRequests))
    func aRowNamesItsPullRequest() async throws {
        let store = try await appearedChooser(own: [try own(8, "Add a lint rule", isDraft: true)])

        let row = try #require(store.state.yourTurn.first?.row)
        #expect(row.label == "review#8")
        #expect(row.title == "Add a lint rule")
        #expect(row.bar == .state(.draft))
    }

    // MARK: - The chooser around them

    @Test("The owner filter applies to Your Turn and Waiting alike", .tags(.ownPullRequests, .ownerFilter))
    func theOwnerFilterAppliesToBothGroups() async throws {
        let store = try await appearedChooser(own: [
            try own(1, "Mine to act on", owner: "octo", isDraft: true),
            try own(2, "Mine waiting", owner: "octo"),
            try own(3, "Elsewhere to act on", owner: "apple", isDraft: true),
            try own(4, "Elsewhere waiting", owner: "apple")
        ])
        #expect(store.state.owners == ["apple", "octo"])

        await store.send(.ownerSelected("apple")) { $0.$selectedOwner.withLock { $0 = "apple" } }

        #expect(store.state.yourTurn.map(\.row.title) == ["Elsewhere to act on"])
        #expect(store.state.waiting.map(\.row.title) == ["Elsewhere waiting"])
    }

    @Test("j and k walk Your Turn, then Waiting, then Recent", .tags(.ownPullRequests, .chooserKeys))
    func theRowsAreWalkedInOrder() async throws {
        let mine = try own(1, "Act", isDraft: true)
        let waiting = try own(2, "Wait")
        let store = try await appearedChooser(own: [mine, waiting])

        #expect(store.state.chooserSelections == [.ownPullRequest(mine.url), .ownPullRequest(waiting.url)])
    }

    @Test("Opening a row opens its review in the same window", .tags(.ownPullRequests))
    func aRowOpensItsReview() async throws {
        emptyTheChooser()
        let mine = try own(8, "Add a lint rule")
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubTokenStore.read = { "token" }
            $0.date = .constant(openedAt)
        }

        await store.send(.chooserRowOpened(.ownPullRequest(mine.url))) {
            $0.$recentReviews.withLock { $0 = [.pullRequest(mine.url, at: openedAt)] }
        }
        await store.receive(\.pullRequestOpened)
        await store.receive(\.delegate.openPullRequest, mine.url)
    }

    @Test("A row's context menu opens the pull request on GitHub", .tags(.ownPullRequests))
    func theContextMenuOpensGitHub() async throws {
        let mine = try own(8, "Add a lint rule")
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.webBrowser.open = { url in opened.withValue { $0.append(url) } }
        }

        await store.send(.gitHubPageRequested(.ownPullRequest(mine.url)))

        #expect(opened.value == [mine.url])
    }

    @Test("o opens the highlighted row on GitHub, as its context menu does", .tags(.ownPullRequests, .chooserKeys))
    func oOpensTheRowOnGitHub() async throws {
        let mine = try own(8, "Add a lint rule", isDraft: true)
        let opened = LockIsolated<[URL]>([])
        let store = try await appearedChooser(own: [mine])
        store.dependencies.webBrowser.open = { url in opened.withValue { $0.append(url) } }

        await store.send(.chooserSelectionChanged(.ownPullRequest(mine.url)))
        await store.send(.chooserKeyPressed(KeyInput(.o)))
        await store.receive(\.gitHubPageRequested)

        #expect(opened.value == [mine.url])
    }

    // MARK: - Asking the host

    @Test("Every appearance asks again and replaces what was listed", .tags(.ownPullRequests))
    func everyAppearanceAsksAgain() async throws {
        let answers = try LockIsolated<[[OwnPullRequest]]>([
            [own(1, "First", isDraft: true)],
            [own(2, "Second")]
        ])
        let store = try await appearedChooser(answering: {
            answers.withValue { $0.removeFirst() }
        })
        #expect(store.state.yourTurn.map(\.row.title) == ["First"])

        await store.send(.chooserAppeared)
        await store.receive(\.fullSweepRequested)
        await store.receive(\.reviewRequestsResponse)
        await store.receive(\.ownPullRequestsResponse) {
            $0.ownPullRequests = .answered([DatedOwnPullRequest(pullRequest: try own(2, "Second"), ageInDays: 0)])
        }

        #expect(store.state.yourTurn.isEmpty)
        #expect(store.state.waiting.map(\.row.title) == ["Second"])
    }

    @Test("Waiting holds its place while the host is asked, as Your Turn does", .tags(.ownPullRequests))
    func waitingHoldsItsPlaceWhileAsking() async throws {
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { "token" }
        }
        #expect(store.state.isAskingForWaiting)
        #expect(store.state.showsWaitingGroup)

        store.exhaustivity = .off(showSkippedAssertions: false)
        await store.send(.chooserAppeared)
        await store.receive(\.ownPullRequestsResponse)

        #expect(store.state.isAskingForWaiting == false)
        #expect(store.state.showsWaitingGroup)
        #expect(store.state.waitingPlaceholder == .empty)
    }

    @Test("An answered group with nothing in it keeps its header over a placeholder",
          .tags(.ownPullRequests, .emptyGroupPlaceholder))
    func anAnsweredEmptyGroupShowsItsPlaceholder() async throws {
        let store = try await appearedChooser(own: [])

        #expect(store.state.showsYourTurnGroup && store.state.showsWaitingGroup)
        #expect(store.state.yourTurnPlaceholder == .empty)
        #expect(store.state.waitingPlaceholder == .empty)
        // A placeholder is no row: nothing to land on.
        #expect(store.state.chooserSelections.isEmpty)
        #expect(store.state.highlightedChooserRow == nil)
    }

    @Test("A group with rows has no placeholder", .tags(.ownPullRequests, .emptyGroupPlaceholder))
    func aGroupWithRowsHasNoPlaceholder() async throws {
        let store = try await appearedChooser(own: [try own(1, "Draft", isDraft: true)])

        #expect(store.state.yourTurnPlaceholder == nil)
        #expect(store.state.waitingPlaceholder == .empty)
    }

    @Test("Under an owner, an empty group says it has nothing from them",
          .tags(.ownerFilter, .emptyGroupPlaceholder))
    func anOwnersEmptyGroupSaysSo() async throws {
        let store = try await appearedChooser(own: [try own(1, "Draft", isDraft: true)])

        await store.send(.ownerSelected("someone-else")) {
            $0.$selectedOwner.withLock { $0 = "someone-else" }
        }

        #expect(store.state.yourTurnPlaceholder == .nothingFrom("someone-else"))
        #expect(store.state.waitingPlaceholder == .nothingFrom("someone-else"))
        await store.send(.ownerSelected(nil)) { $0.$selectedOwner.withLock { $0 = nil } }
    }

    @Test("No token, no network or a refusal leave both groups out, with no banner", .tags(.ownPullRequests))
    func aFailureIsNoGroups() async throws {
        let answers = try LockIsolated<[[OwnPullRequest]?]>([[own(1, "Listed", isDraft: true)], nil])
        let store = try await appearedChooser(answering: { answers.withValue { $0.removeFirst() } })

        await store.send(.chooserAppeared)
        await store.receive(\.fullSweepRequested)
        await store.receive(\.reviewRequestsResponse)
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .refused }

        #expect(store.state.yourTurn.isEmpty)
        #expect(store.state.waiting.isEmpty)
        // No answer, so no placeholder either: the groups are simply not there.
        #expect(store.state.showsWaitingGroup == false)
        #expect(store.state.waitingPlaceholder == nil)
        #expect(store.state.launchFailure == nil)
    }

    // MARK: - Fixtures

    /// One rule of the grouping, with the pull request that exercises it, titled by the rule.
    struct Rule: Sendable, CustomTestStringConvertible {
        let name: String
        let isYourTurn: Bool
        let make: @Sendable (String) throws -> OwnPullRequest

        init(_ name: String, isYourTurn: Bool, make: @escaping @Sendable (String) throws -> OwnPullRequest) {
            self.name = name
            self.isYourTurn = isYourTurn
            self.make = make
        }

        var testDescription: String { name }

        static let all: [Self] = [
            Self("A draft", isYourTurn: true) { try own(1, $0, isDraft: true) },
            Self("An unresolved comment", isYourTurn: true) { try own(1, $0, unresolvedThreads: 1) },
            Self("A conflict", isYourTurn: true) { try own(1, $0, hasConflicts: true) },
            Self("Behind base", isYourTurn: true) { try own(1, $0, isBehindBase: true) },
            Self("Failing checks", isYourTurn: true) { try own(1, $0, checks: .failing(check: "Tests")) },
            Self("No reviewer and no review", isYourTurn: true) { try own(1, $0, hasRequestedReviewer: false) },
            Self("A human review", isYourTurn: true) { try own(1, $0, review: .init(.commented, by: "lena")) },
            Self("Ready to merge", isYourTurn: true) { try own(1, $0, review: .init(.approved, by: "lena")) },
            Self("Awaiting review", isYourTurn: false) { try own(1, $0) },
            Self("Running checks", isYourTurn: false) { try own(1, $0, checks: .running) },
            Self("Auto-merge over an approval", isYourTurn: false) { try own(1, $0, autoMerge: true, review: .init(.approved, by: "lena")) },
            Self("Auto-merge with no reviewer", isYourTurn: true) { try own(1, $0, hasRequestedReviewer: false, autoMerge: true) },
            Self("A conflict outweighs approved auto-merge", isYourTurn: true) { try own(1, $0, hasConflicts: true, autoMerge: true, review: .init(.approved, by: "lena")) }
        ]
    }

    private func appearedChooser(
        own pullRequests: [OwnPullRequest],
        now: Date? = nil
    ) async throws -> TestStoreOf<LaunchFeature> {
        try await appearedChooser(now: now, answering: { pullRequests })
    }

    /// A chooser with no recent row and no review request, over the reviewer's own pull requests.
    private func appearedChooser(
        now: Date? = nil,
        answering answer: @escaping @Sendable () -> [OwnPullRequest]?
    ) async throws -> TestStoreOf<LaunchFeature> {
        emptyTheChooser()
        let now = try now ?? utcDate("2026-10-28T12:00:00Z")
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = answer
            $0.gitHubTokenStore.read = { "token" }
            $0.date = .constant(now)
            $0.calendar = utcCalendar
        }
        // Asserted by the tests above through the groups they resolve, not by restating the answer.
        store.exhaustivity = .off(showSkippedAssertions: false)
        await store.send(.chooserAppeared)
        await store.receive(\.fullSweepRequested)
        await store.receive(\.reviewRequestsResponse)
        await store.receive(\.ownPullRequestsResponse)
        store.exhaustivity = .on
        return store
    }
}

private let utcCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar
}()

private func utcDate(_ string: String) throws -> Date {
    try #require(try? Date(string, strategy: .iso8601))
}

/// One of the reviewer's own pull requests, open and waiting on a requested reviewer unless told
/// otherwise; updated at noon on the chooser's own day.
func own(
    _ number: Int,
    _ title: String,
    owner: String = "octo",
    base: String = "main",
    updated: Date = Date(timeIntervalSince1970: 1_793_188_800),
    isDraft: Bool = false,
    hasConflicts: Bool = false,
    isBehindBase: Bool = false,
    checks: OwnPullRequest.Checks = .passing,
    hasRequestedReviewer: Bool = true,
    autoMerge: Bool = false,
    review: HumanReview? = nil,
    unresolvedThreads: Int = 0
) throws -> OwnPullRequest {
    let locator = try #require(PullRequestLocator(owner: owner, repository: "review", number: number))
    return OwnPullRequest(
        url: locator.webURL,
        title: title,
        updated: updated,
        isDraft: isDraft,
        base: base,
        hasConflicts: hasConflicts,
        isBehindBase: isBehindBase,
        checks: checks,
        hasRequestedReviewer: hasRequestedReviewer,
        autoMerge: autoMerge,
        review: review,
        unresolvedThreads: unresolvedThreads
    )
}
