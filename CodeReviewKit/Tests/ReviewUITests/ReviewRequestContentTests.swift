import Foundation
import Models
import Testing

@testable import ReviewUI

/// `DatedReviewRequest.content` — the chooser row's own reading of a waiting review. The
/// domain type and its search are `ReviewAdapterGitHub`'s, scripted there; `content` is the
/// one member `ReviewUI` adds to it, and the one no other test target can see.
@Suite("Review request content")
struct ReviewRequestContentTests {
    @Test("A waiting review is listed as repo#n and its title", .tags(.reviewRequests))
    func aWaitingReviewIsListedByItsTitle() throws {
        let waiting = try waitingReview()

        let content = waiting.dated().content

        #expect(content.row.label == "review#41")
        #expect(content.row.title == "Widen the context around a change")
        #expect(content.row.detail == .reviewRequested(requester: nil))
        #expect(content.selection == .request(waiting.url))
    }

    @Test("An address that no longer reads as a pull request still lists", .tags(.reviewRequests))
    func anUnparseableAddressStillLists() throws {
        let url = try #require(URL(string: "https://github.com/octo/review/issues/7"))

        let content = ReviewRequest(url: url, title: "Something else", updated: .distantPast).dated().content

        #expect(content.row.label == "https://github.com/octo/review/issues/7")
        #expect(content.row.title == "Something else")
    }

    @Test("A waiting review that is still a draft is coloured as one", .tags(.pullRequestStateColour))
    func aDraftIsColouredAsADraft() throws {
        let url = try #require(URL(string: "https://github.com/octo/review/pull/41"))
        let draft = ReviewRequest(url: url, title: "Not offered yet", updated: .distantPast, isDraft: true)

        #expect(draft.dated().content.row.bar == .state(.draft))
        // The search behind the chooser is `is:open`, so a row it hands over otherwise reads open.
        #expect(try waitingReview().dated().content.row.bar == .state(.open))
    }
}

/// `RecentReview.content(facts:)` — the row the chooser's *Recent* group draws.
@Suite("Recent review content")
struct RecentReviewContentTests {
    @Test("A recent row's bar is its pull request's state, or the local repository's own", .tags(.chooserStateBars))
    func aRecentRowCarriesItsStateBar() throws {
        let tree = RecentReview.workingTree(grant: GrantID(), label: "/demo/CodeReview", at: .distantPast)
        let url = try #require(URL(string: "https://github.com/octo/review/pull/41"))
        let pullRequest = RecentReview.pullRequest(url, at: .distantPast)

        #expect(tree.content(facts: nil).row.bar == .local)
        #expect(pullRequest.content(facts: facts(state: .merged)).row.bar == .state(.merged))
        #expect(pullRequest.content(facts: facts(state: .draft)).row.bar == .state(.draft))
        // No answer from the host is no state, and no colour pretends to be one.
        #expect(pullRequest.content(facts: nil).row.bar == .unknown)
    }

    @Test("A recent pull request reads as the pull-request row: repo#n, its title, and where it went",
          .tags(.pullRequestRowTitle))
    func aRecentPullRequestReadsAsThePullRequestRow() throws {
        let url = try #require(URL(string: "https://github.com/octo/review/pull/41"))
        let pullRequest = RecentReview.pullRequest(url, at: .distantPast)

        let answered = pullRequest.content(facts: facts(state: .merged)).row
        #expect(answered.label == "review#41")
        #expect(answered.title == "Widen the context around a change")
        #expect(answered.detail == .pullRequest(.merged, base: "main"))

        let unanswered = pullRequest.content(facts: nil).row
        #expect(unanswered.label == "review#41")
        #expect(unanswered.title == nil)
        #expect(unanswered.detail == .repository("octo/review"))
    }

    @Test("A local repository takes the same row: its folder's name, and the folder it sits in", .tags(.recentReviews))
    func aWorkingTreeReadsAsTheSameRow() {
        let tree = RecentReview.workingTree(grant: GrantID(), label: "/demo/CodeReview", at: .distantPast)

        let row = tree.content(facts: nil).row

        #expect(row.label == "CodeReview")
        #expect(row.title == nil)
        #expect(row.detail == .folder("/demo"))
    }
}

private func facts(state: PullRequestFacts.State) -> PullRequestFacts {
    PullRequestFacts(
        title: "Widen the context around a change",
        body: "",
        author: "octo",
        baseBranch: "main",
        headBranch: "widen-context",
        state: state
    )
}

/// The one waiting review this target hands around, addressed the way the app addresses one — the
/// same fixture `ReviewAdapterGitHubTests` scripts its own coverage against.
func waitingReview(
    title: String = "Widen the context around a change",
    updated: Date = Date(timeIntervalSince1970: 1_777_887_000)
) throws -> ReviewRequest {
    let url = try #require(URL(string: "https://github.com/octo/review/pull/41"))
    return ReviewRequest(url: url, title: title, updated: updated)
}
