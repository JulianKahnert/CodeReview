import Testing

@testable import Models

/// The live seam is two implementations behind one dependency key, and `.routed` is the whole of
/// what decides between them: a `.workingTree` ref goes to `local`, a `.pullRequest` one to
/// `gitHub`. Driven with two scripted stubs — no real adapter, no network, no file system — so the
/// dispatch itself is what is under test, not either implementation behind it.
@Suite("Seam routing")
struct ReviewAdapterRoutingTests {
    private enum StubError: Error, Equatable {
        case local
        case gitHub
    }

    private static func stub(_ error: StubError) -> ReviewAdapter {
        var adapter = ReviewAdapter()
        adapter.changedFiles = { _, _, _ in throw error }
        adapter.changes = { _, _, _ in
            AsyncStream { continuation in
                continuation.yield(.failure(error))
                continuation.finish()
            }
        }
        return adapter
    }

    private static let routed = ReviewAdapter.routed(local: stub(.local), gitHub: stub(.gitHub))

    private static let workingTree = ReviewRef.workingTree(GrantID())

    @Test("A working tree ref dispatches to the local adapter")
    func workingTreeDispatchesLocal() async throws {
        await #expect(throws: StubError.local) {
            try await Self.routed.changedFiles(Self.workingTree, .default, .all)
        }
    }

    @Test("A pull request ref dispatches to the GitHub adapter")
    func pullRequestDispatchesGitHub() async throws {
        let locator = try #require(PullRequestLocator(owner: "octocat", repository: "hello-world", number: 1))
        await #expect(throws: StubError.gitHub) {
            try await Self.routed.changedFiles(.pullRequest(locator), .default, .all)
        }
    }

    @Test("The subscription carries the same dispatch as an element, and does not end on nothing")
    func theSubscriptionDispatchesTheSameWay() async throws {
        var results = Self.routed.changes(Self.workingTree, .default, .all).makeAsyncIterator()
        let first = try #require(await results.next())

        // An empty stream would render as a working tree with no changes in it (ADR-006).
        #expect(throws: StubError.local) { try first.get() }
    }
}
