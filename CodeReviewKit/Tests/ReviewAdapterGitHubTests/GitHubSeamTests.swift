import Clocks
import Dependencies
import Foundation
import Models
import Testing

@testable import ReviewAdapterGitHub

/// The seam's front door: the two refusals that happen before a request could be made, and in the
/// order that matters — a working tree ref must not send anybody looking for a credential for it.
@Suite("GitHub seam")
struct GitHubSeamTests {
    @Test("With no credential the seam refuses instead of asking the host")
    func noTokenIsUnauthorized() async throws {
        let review = try pullRequestRef("https://github.com/octo/review/pull/41")

        await withDependencies {
            $0.gitHubTokenStore.read = { nil }
        } operation: {
            await #expect(throws: ReviewError.unauthorized(host: "github.com")) {
                try await ReviewAdapter.gitHubPullRequest.changedFiles(review, .default, .all)
            }
        }
    }

    @Test("A blank credential is no credential")
    func aBlankTokenIsUnauthorized() async throws {
        let review = try pullRequestRef("https://github.com/octo/review/pull/41")

        await withDependencies {
            $0.gitHubTokenStore.read = { "" }
        } operation: {
            await #expect(throws: ReviewError.unauthorized(host: "github.com")) {
                try await ReviewAdapter.gitHubPullRequest.setViewed(
                    review,
                    .file(ChangedFile(path: "a.swift", change: .modified, diff: .unavailable)),
                    true
                )
            }
        }
    }

    @Test("The subscription carries the refusal as an element rather than ending on nothing")
    func theSubscriptionCarriesTheRefusal() async throws {
        let review = try pullRequestRef("https://github.com/octo/review/pull/41")

        let stream = withDependencies {
            $0.gitHubTokenStore.read = { nil }
            // A missing token is worth polling for — it can be saved while the review is open — so
            // the poll loop starts, and a test clock is what keeps it from waiting on a real second.
            $0.continuousClock = TestClock()
        } operation: {
            ReviewAdapter.gitHubPullRequest.changes(review, .default, .all)
        }

        var results = stream.makeAsyncIterator()
        let first = try #require(await results.next())

        #expect(throws: ReviewError.unauthorized(host: "github.com")) { try first.get() }
    }

    @Test("A working tree ref is refused before any credential is looked for")
    func theRefKindComesBeforeTheToken() async throws {
        let review = ReviewRef.workingTree(GrantID())

        // The token store is unimplemented here on purpose: reaching it would record an issue, and
        // a ref this adapter cannot serve must not make this app go looking in a Keychain.
        await #expect(throws: ReviewError.unsupported(operation: "pull request access", review: review)) {
            try await ReviewAdapter.gitHubPullRequest.changedFiles(review, .default, .all)
        }
    }

    private func pullRequestRef(_ string: String) throws -> ReviewRef {
        let url = try #require(URL(string: string))
        let locator = try #require(PullRequestLocator(url: url))
        return .pullRequest(locator)
    }
}
