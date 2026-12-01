import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Models
import Testing

@testable import ReviewMCP

/// Which window answers a tool call, and what Claude Code is told when none can.
@Suite("MCP router", .tags(.mcpTools), .dependencies {
    $0.gitHubTokenStore.read = { "token" }
    // A clock nobody advances: the ten-second timeout never fires in a test that is not about it.
    $0.continuousClock = TestClock()
})
struct MCPRouterTests {
    private func pullRequest(_ number: Int) throws -> (review: ReviewRef, locator: PullRequestLocator) {
        let locator = try #require(PullRequestLocator(owner: "octo", repository: "widget", number: number))
        return (.pullRequest(locator), locator)
    }

    private func next(_ requests: AsyncStream<MCPRequest>) async -> MCPRequest? {
        var iterator = requests.makeAsyncIterator()
        return await iterator.next()
    }

    /// What a window does when it closes: stop listening, which ends its stream.
    private func close(_ requests: AsyncStream<MCPRequest>) async {
        let listening = Task { for await _ in requests {} }
        listening.cancel()
        await listening.value
    }

    @Test("The earliest window showing the review is asked, and its answer is the call's")
    func earliestSubscriberAnswers() async throws {
        let (review, _) = try pullRequest(1)
        let router = MCPRouter()
        let first = router.requests(showing: review)
        let second = router.requests(showing: review)

        async let answer = router.ask(.listChanges, about: review)

        let request = try #require(await next(first))
        #expect(request.review == review)
        #expect(request.call == .listChanges)
        request.answer(.removed(id: "proposal-1"))
        #expect(await answer == .removed(id: "proposal-1"))
        await close(second)
    }

    @Test("Only a window showing that review hears the request")
    func otherReviewsAreNotAsked() async throws {
        let (review, _) = try pullRequest(1)
        let (other, _) = try pullRequest(2)
        let router = MCPRouter()
        let chooser = router.requests(showing: nil)
        let elsewhere = router.requests(showing: other)
        let here = router.requests(showing: review)

        async let answer = router.ask(.describe, about: review)

        let request = try #require(await next(here))
        request.answer(.updated(id: "x"))
        #expect(await answer == .updated(id: "x"))
        await close(chooser)
        await close(elsewhere)
    }

    @Test("The first answer wins and a later one is dropped")
    func firstAnswerWins() async throws {
        let (review, _) = try pullRequest(1)
        let router = MCPRouter()
        let window = router.requests(showing: review)

        async let answer = router.ask(.describe, about: review)

        let request = try #require(await next(window))
        request.answer(.updated(id: "first"))
        request.answer(.updated(id: "second"))
        #expect(await answer == .updated(id: "first"))
    }

    @Test("A window that went away is skipped for the next one showing the review")
    func closedWindowFallsThrough() async throws {
        let (review, _) = try pullRequest(1)
        let router = MCPRouter()
        let closed = router.requests(showing: review)
        let open = router.requests(showing: review)
        await close(closed)

        async let answer = router.ask(.listChanges, about: review)

        let request = try #require(await next(open))
        request.answer(.updated(id: "x"))
        #expect(await answer == .updated(id: "x"))
    }

    @Test("A review nobody shows is a refusal that names it and the way to open it")
    func nobodyShowingIt() async throws {
        let (review, _) = try pullRequest(7)
        let router = MCPRouter()

        let answer = await router.ask(.listChanges, about: review)

        #expect(answer == .refused("No window in CodeReview shows octo/widget #7. Call review_open with its URL first."))
    }

    @Test("A window that never answers costs ten seconds and a refusal")
    func timeout() async throws {
        let clock = TestClock()
        let (review, _) = try pullRequest(1)
        let router = withDependencies { $0.continuousClock = clock } operation: { MCPRouter() }
        let window = router.requests(showing: review)

        async let answer = router.ask(.listChanges, about: review)
        _ = await next(window)
        await Task.megaYield()
        await clock.advance(by: .seconds(10))

        #expect(await answer == .refused("CodeReview did not answer in time."))
    }

    @Test("Every pull request on screen is described once, working trees and the chooser left out")
    func describeAllDedupes() async throws {
        let (first, _) = try pullRequest(1)
        let (second, _) = try pullRequest(2)
        let router = MCPRouter()
        let chooser = router.requests(showing: nil)
        let windows = [
            router.requests(showing: first),
            router.requests(showing: second),
            router.requests(showing: first),
            router.requests(showing: .workingTree(GrantID()))
        ]

        async let summaries = router.describeAll()

        // Each pull request is asked of its earliest window only; the duplicate and the tree stay silent.
        for (index, window) in windows.prefix(2).enumerated() {
            let request = try #require(await next(window))
            #expect(request.call == .describe)
            request.answer(.described(MCPReviewSummary(
                review: request.review,
                title: "Pull request \(index + 1)",
                head: "sha\(index + 1)"
            )))
        }

        let described = await summaries
        #expect(described.map(\.title) == ["Pull request 1", "Pull request 2"])
        await close(chooser)
    }

    // MARK: - Opening a pull request

    /// What `AppFeature` does with the two open calls: take them, and say so.
    private func accepting(_ requests: AsyncStream<MCPRequest>, recording calls: LockIsolated<[MCPCall]>) -> Task<Void, Never> {
        Task {
            for await request in requests {
                calls.withValue { $0.append(request.call) }
                request.answer(.accepted)
            }
        }
    }

    @Test("A pull request that is already on screen is reported, and nobody is asked to open it")
    func openAlreadyShown() async throws {
        let (review, locator) = try pullRequest(1)
        let router = MCPRouter()
        let calls = LockIsolated<[MCPCall]>([])
        let window = accepting(router.requests(showing: review), recording: calls)
        let chooser = accepting(router.requests(showing: nil), recording: calls)
        defer {
            window.cancel()
            chooser.cancel()
        }

        let outcome = await router.open(locator)
        await Task.megaYield()

        #expect(outcome == .alreadyOpen)
        #expect(calls.value.isEmpty)
    }

    @Test("A window on the chooser takes the pull request, and the tool waits for a window to show it")
    func openThroughTheChooser() async throws {
        let (review, locator) = try pullRequest(1)
        let router = MCPRouter()
        let chooser = router.requests(showing: nil)

        async let outcome = router.open(locator)

        let request = try #require(await next(chooser))
        #expect(request.call == .open)
        #expect(request.review == review)
        request.answer(.accepted)
        // The chooser installs the review, which is a window that now shows it.
        let window = router.requests(showing: review)
        #expect(await outcome == .opened)
        await close(window)
    }

    @Test("With every window on a review, one is asked for a new window, and the new window's chooser takes the pull request")
    func openThroughANewWindow() async throws {
        let (review, locator) = try pullRequest(1)
        let (busyReview, _) = try pullRequest(2)
        let router = MCPRouter()
        let busy = router.requests(showing: busyReview)

        async let outcome = router.open(locator)

        let ask = try #require(await next(busy))
        #expect(ask.call == .openWindow)
        ask.answer(.accepted)
        // The shell opens the window and its `.task` subscribes a moment later.
        let chooser = router.requests(showing: nil)
        let request = try #require(await next(chooser))
        #expect(request.call == .open)
        #expect(request.review == review)
        request.answer(.accepted)
        let window = router.requests(showing: review)
        #expect(await outcome == .opened)
        await close(window)
    }

    @Test("With no window at all nothing is opened behind the reviewer's back, and the refusal says what to do")
    func openWithoutAnyWindow() async throws {
        let (_, locator) = try pullRequest(1)
        let router = MCPRouter()

        #expect(await router.open(locator) == .refused(
            "CodeReview has no window open. Ask the reviewer to open one with ⌘N, then call review_open again."
        ))
    }

    @Test("A window that refuses the pull request passes its sentence on")
    func openRefusedByTheWindow() async throws {
        let (_, locator) = try pullRequest(1)
        let router = MCPRouter()
        let chooser = router.requests(showing: nil)

        async let outcome = router.open(locator)

        let request = try #require(await next(chooser))
        request.answer(.refused("That window already shows a review."))
        #expect(await outcome == .refused("That window already shows a review."))
    }

    @Test("A new window that never appears is a refusal after five seconds")
    func openTimesOutWaitingForAWindow() async throws {
        let clock = TestClock()
        let (_, locator) = try pullRequest(1)
        let (busyReview, _) = try pullRequest(2)
        let router = withDependencies { $0.continuousClock = clock } operation: { MCPRouter() }
        let busy = router.requests(showing: busyReview)

        async let outcome = router.open(locator)
        let ask = try #require(await next(busy))
        ask.answer(.accepted)
        await Task.megaYield()
        await clock.advance(by: .seconds(5))

        #expect(await outcome == .refused(
            "CodeReview could not open a new window. Ask the reviewer to open one with ⌘N, then call review_open again."
        ))
    }

    @Test("A chooser that takes the address but never shows the review is a refusal after ten seconds")
    func openTimesOutWaitingForTheReview() async throws {
        let clock = TestClock()
        let (_, locator) = try pullRequest(1)
        let router = withDependencies { $0.continuousClock = clock } operation: { MCPRouter() }
        let chooser = router.requests(showing: nil)

        async let outcome = router.open(locator)
        let request = try #require(await next(chooser))
        request.answer(.accepted)
        await Task.megaYield()
        await clock.advance(by: .seconds(10))

        #expect(await outcome == .refused("CodeReview did not open octo/widget #1 in time."))
    }

    @Test("Without a token the chooser still gets the address, so the reviewer is asked for one, and Claude Code is told to retry")
    func openWithoutToken() async throws {
        let (_, locator) = try pullRequest(1)
        let router = withDependencies { $0.gitHubTokenStore.read = { nil } } operation: { MCPRouter() }
        let chooser = router.requests(showing: nil)

        async let outcome = router.open(locator)

        let request = try #require(await next(chooser))
        #expect(request.call == .open)
        request.answer(.accepted)
        #expect(await outcome == .refused(
            "CodeReview has no GitHub token yet; the reviewer was asked for one. Call review_open again once it is saved."
        ))
    }
}
