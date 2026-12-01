import Foundation
import Testing

@testable import Models

/// The chooser's rows, and the two limits that split what is kept from what is shown:
/// `storageLimit` reaches back a thousand deep so a repository reviewed months ago still resumes
/// from its own row, `displayLimit` renders only the newest twenty.
@Suite("Recent reviews")
struct RecentReviewTests {
    private let openedAt = Date(timeIntervalSince1970: 1_770_000_000)

    @Test("Recording moves an existing row to the head rather than duplicating it", .tags(.recentReviews))
    func recordingDeduplicatesByID() {
        let first = workingTree("first")
        let second = workingTree("second")
        let rows = [second, first].recording(workingTree("first", label: "first-reopened"))

        #expect(rows.map(\.id) == [first.id, second.id])
        #expect(rows.first?.label == "first-reopened")
    }

    @Test("Recording keeps up to the storage limit, and the oldest falls off past it", .tags(.recentReviews))
    func recordingTrimsAtTheStorageLimit() {
        let existing = (0..<[RecentReview].storageLimit).map { workingTree("repo\($0)") }

        let rows = existing.recording(workingTree("oneTooMany"))

        #expect(rows.count == [RecentReview].storageLimit)
        #expect(rows.first?.label == "oneTooMany")
        // The oldest row, and only it, is the one that fell off.
        #expect(rows.contains { $0.label == "repo\([RecentReview].storageLimit - 1)" } == false)
    }

    @Test("The storage limit reaches further back than the chooser ever shows", .tags(.recentReviews))
    func theDisplayLimitIsFarSmallerThanStorage() {
        #expect([RecentReview].displayLimit < [RecentReview].storageLimit)
        #expect([RecentReview].displayLimit == 20)
    }

    @Test("Forgetting a row drops it by id alone, and leaves the rest in place", .tags(.recentReviews))
    func forgettingDropsByID() {
        let first = workingTree("first")
        let second = workingTree("second")

        let rows = [second, first].forgetting(first.id)

        #expect(rows == [second])
    }

    // MARK: - The pull-request cap (issue #146)

    @Test("Recording a twenty-first pull-request row drops the oldest pull-request row", .tags(.recentReviews))
    func recordingCapsPullRequestsAtTheDisplayLimit() {
        let existing = (1...[RecentReview].displayLimit).map { pullRequest($0) }

        let rows = existing.recording(pullRequest(999))

        #expect(rows.count == [RecentReview].displayLimit)
        #expect(rows.first?.label == "octo/review #999")
        // The oldest pull request, and only it, is the one that fell off.
        #expect(rows.contains { $0.label == "octo/review #\([RecentReview].displayLimit)" } == false)
    }

    @Test("Working-tree rows are untouched by the pull-request cap and still reach the storage limit",
          .tags(.recentReviews))
    func workingTreeRowsStillReachTheStorageLimit() {
        let existing = (0..<[RecentReview].storageLimit).map { workingTree("repo\($0)") }

        let rows = existing.recording(workingTree("oneTooMany"))

        #expect(rows.count == [RecentReview].storageLimit)
        #expect(rows.first?.label == "oneTooMany")
    }

    @Test("A store of mixed rows keeps every working tree and exactly the display limit of pull requests",
          .tags(.recentReviews))
    func mixedStoreKeepsAllWorkingTreesAndCappedPullRequests() {
        let trees = (0..<10).map { workingTree("repo\($0)") }
        let pullRequests = (1...([RecentReview].displayLimit + 5)).map { pullRequest($0) }
        let mixed = (trees + pullRequests).capped()

        #expect(mixed.filter { !$0.ref.isPullRequest }.count == trees.count)
        #expect(mixed.filter(\.ref.isPullRequest).count == [RecentReview].displayLimit)
    }

    @Test("Capping an already-capped store changes nothing", .tags(.recentReviews))
    func cappedIsIdempotent() {
        let trees = (0..<10).map { workingTree("repo\($0)") }
        let pullRequests = (1...[RecentReview].displayLimit).map { pullRequest($0) }
        let once = (trees + pullRequests).capped()

        #expect(once.capped() == once)
    }

    private func workingTree(_ label: String) -> RecentReview {
        workingTree(label, label: label)
    }

    private func workingTree(_ seed: String, label: String) -> RecentReview {
        .workingTree(grant: GrantID(rawValue: "test:\(seed)") ?? GrantID(), label: label, at: openedAt)
    }

    private func pullRequest(_ number: Int) -> RecentReview {
        guard let locator = PullRequestLocator(owner: "octo", repository: "review", number: number) else {
            preconditionFailure("Fixture number is not a well-formed pull request number: \(number)")
        }
        return .pullRequest(locator, at: openedAt)
    }
}
