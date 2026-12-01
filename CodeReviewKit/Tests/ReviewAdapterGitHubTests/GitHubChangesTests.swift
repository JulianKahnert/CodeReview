import Clocks
import ConcurrencyExtras
import Dependencies
import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// The half of the subscription a pull request has to do for itself: a poll where a working tree has
/// FSEvents. What is *worth* emitting is `ChangeStream`'s, shared with `.libGit2` and tested there —
/// so these drive the clock and assert on what the poll costs.
@Suite("GitHub changes")
struct GitHubChangesTests {
    @Test("The current state arrives at once, and a pull request that did not move stays quiet")
    func theFirstElementNeedsNoPoll() async throws {
        let clock = TestClock()
        let host = try pollingHost(files: { [GitHubFixtures.file("a.swift", patch: patch)] })
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        let emissions = LockIsolated(0)
        let consumer = Task {
            for await _ in stream {
                emissions.withValue { $0 += 1 }
            }
        }
        defer { consumer.cancel() }

        await letThePollRun()
        #expect(emissions.value == 1)

        // The first poll finds a 200 (it has no ETag yet), so the review is re-read — and the answer
        // is the same one, which is precisely not an emission (ADR-006).
        await clock.advance(by: GitHubPullRequest.pollInterval)
        await letThePollRun()
        await clock.advance(by: .milliseconds(200))
        await letThePollRun()

        #expect(emissions.value == 1)
    }

    @Test("A pull request that moved is re-read and handed on", .tags(.pullRequestPolling))
    func aChangedPullRequestIsEmitted() async throws {
        let clock = TestClock()
        let second = LockIsolated(false)
        let host = try pollingHost(files: {
            second.value
                ? [GitHubFixtures.file("a.swift", patch: patch), GitHubFixtures.file("b.swift", patch: patch)]
                : [GitHubFixtures.file("a.swift", patch: patch)]
        })
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        var results = stream.makeAsyncIterator()
        #expect(try #require(await results.next()).get().files.map(\.path) == ["a.swift"])

        second.setValue(true)
        await clock.advance(by: GitHubPullRequest.pollInterval)
        await letThePollRun()
        await clock.advance(by: .milliseconds(200))

        #expect(try #require(await results.next()).get().files.map(\.path) == ["a.swift", "b.swift"])
    }

    @Test("A 304 is not a change: nothing is re-read, and nothing is emitted")
    func aNotModifiedPollCostsNothing() async throws {
        let clock = TestClock()
        let moved = LockIsolated(false)
        let host = try pollingHost(
            files: {
                moved.value
                    ? [GitHubFixtures.file("a.swift", patch: patch), GitHubFixtures.file("b.swift", patch: patch)]
                    : [GitHubFixtures.file("a.swift", patch: patch)]
            },
            // Answers 304 to every poll that carries the ETag it was given.
            notModified: true
        )
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        let emissions = LockIsolated(0)
        let consumer = Task {
            for await _ in stream {
                emissions.withValue { $0 += 1 }
            }
        }
        defer { consumer.cancel() }

        await letThePollRun()
        // Past the first poll, which has no ETag to send yet.
        await clock.advance(by: GitHubPullRequest.pollInterval)
        await letThePollRun()
        await clock.advance(by: .milliseconds(200))
        await letThePollRun()
        let settled = emissions.value

        moved.setValue(true)
        await clock.advance(by: GitHubPullRequest.pollInterval)
        await letThePollRun()
        await clock.advance(by: .milliseconds(200))
        await letThePollRun()

        // The host says nothing changed, so nothing is asked of it — that free 304 is what makes a
        // fifteen-second cadence affordable at all.
        #expect(emissions.value == settled)
    }

    @Test("A poll that fails is carried as a value, and the next one recovers over a quiet pull request")
    func aFailedPollDoesNotEndTheStream() async throws {
        let clock = TestClock()
        let failing = LockIsolated(true)
        let host = try gitHubHost { call in
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list([GitHubFixtures.file("a.swift", patch: patch)]))
            }
            if call.path.contains("/graphql") {
                return .graphQL(GitHubFixtures.viewedStates([]))
            }
            // Only a poll carries the ETag, so only a poll fails here — the read itself is healthy.
            guard call.headers["If-None-Match"] != nil else {
                return .json(GitHubFixtures.pullRequest(), headers: ["ETag": "\"tag\""])
            }
            guard !failing.value else { return .failure(500, message: "Internal Server Error") }
            // What a real host answers a conditional request over a pull request nobody has touched:
            // 304, for as long as the review stays open. The recovery cannot wait for a push.
            return GitHubAnswer(status: 304, body: "", headers: ["ETag": "\"tag\""])
        }
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        // Collected rather than awaited one by one: an element that never comes has to fail the
        // case, not hang it.
        let results = LockIsolated<[Result<ChangeSet, any Error>]>([])
        let consumer = Task {
            for await result in stream {
                results.withValue { $0.append(result) }
            }
        }
        defer { consumer.cancel() }

        await letThePollRun()
        #expect(try results.value.map { try $0.get().files.map(\.path) } == [["a.swift"]])

        // The first poll stores the ETag; the second carries it and fails.
        await pollOnce(clock)
        await pollOnce(clock)

        #expect(results.value.count == 2)
        #expect(throws: ReviewError.commandFailed(command: "GET pulls/41", status: 500, message: "Internal Server Error")) {
            try results.value.last?.get()
        }

        failing.setValue(false)
        await pollOnce(clock)

        // The host recovered on its own, without the review being reopened and without the pull
        // request moving (ADR-006) — which only happens if the failed poll dropped its ETag.
        #expect(results.value.count == 3)
        #expect(try results.value.last?.get().files.map(\.path) == ["a.swift"])
    }

    @Test("An approval that lands reaches the open review, though the diff never moved", .tags(.pullRequestInfo))
    func aSignalsChangeIsPolledFor() async throws {
        let clock = TestClock()
        let approved = LockIsolated(false)
        let host = try gitHubHost { call in
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list([GitHubFixtures.file("a.swift", patch: patch)]))
            }
            if call.path.contains("/graphql") {
                if call.body.contains("viewerViewedState") { return .graphQL(GitHubFixtures.viewedStates([])) }
                if call.body.contains("reviewThreads") { return .graphQL(GitHubFixtures.reviewThreads([])) }
                if call.body.contains("mergeStateStatus") {
                    return .graphQL(
                        GitHubFixtures.signals(reviewDecision: approved.value ? "APPROVED" : "REVIEW_REQUIRED")
                    )
                }
                return .graphQL(GitHubFixtures.node())
            }
            // The pull request itself never moves here: every conditional read is answered 304,
            // which is exactly the case an ETag poll on its own cannot see through.
            if call.headers["If-None-Match"] != nil {
                return GitHubAnswer(status: 304, body: "", headers: ["ETag": "\"tag\""])
            }
            return .json(GitHubFixtures.pullRequest(), headers: ["ETag": "\"tag\""])
        }
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        let decisions = LockIsolated<[PullRequestFacts.ReviewDecision?]>([])
        let consumer = Task {
            for await result in stream {
                decisions.withValue { $0.append(try? result.get().pullRequest?.signals?.reviewDecision) }
            }
        }
        defer { consumer.cancel() }

        await letThePollRun()
        #expect(decisions.value == [.reviewRequired])

        // Two cycles with nothing moving: the first has no ETag to send and re-reads the same
        // answer, the second is a 304 over signals that did not move either.
        await pollOnce(clock)
        await pollOnce(clock)
        #expect(decisions.value == [.reviewRequired])

        approved.setValue(true)
        await pollOnce(clock)

        #expect(decisions.value == [.reviewRequired, .approved])
    }

    @Test("A spent rate limit is waited out rather than polled into")
    func rateLimitingBacksOff() async throws {
        let clock = TestClock()
        let reset = Date().addingTimeInterval(3_600)
        let host = try gitHubHost { call in
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list([GitHubFixtures.file("a.swift", patch: patch)]))
            }
            if call.path.contains("/graphql") {
                return .graphQL(GitHubFixtures.viewedStates([]))
            }
            if call.headers["If-None-Match"] != nil {
                return .failure(
                    403,
                    message: "API rate limit exceeded",
                    headers: [
                        "X-RateLimit-Remaining": "0",
                        "X-RateLimit-Reset": "\(Int(reset.timeIntervalSince1970))"
                    ]
                )
            }
            return .json(GitHubFixtures.pullRequest(), headers: ["ETag": "\"tag\""])
        }
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        let consumer = Task {
            for await _ in stream {}
        }
        defer { consumer.cancel() }

        await letThePollRun()
        // Two polls: the first stores the ETag, the second is refused and starts the wait.
        await clock.advance(by: GitHubPullRequest.pollInterval)
        await letThePollRun()
        await clock.advance(by: .milliseconds(200))
        await letThePollRun()
        await clock.advance(by: GitHubPullRequest.pollInterval)
        await letThePollRun()
        await clock.advance(by: .milliseconds(200))
        await letThePollRun()
        let refused = host.calls.value.count(where: { $0.headers["If-None-Match"] != nil })

        await clock.advance(by: GitHubPullRequest.pollInterval)
        await letThePollRun()

        // Still waiting for the window to reopen: polling into a spent one would only spend the next.
        #expect(host.calls.value.count(where: { $0.headers["If-None-Match"] != nil }) == refused)
        #expect(refused == 1)
    }

    @Test("A spent GraphQL window backs the poll off, though the diff read is unaffected",
          .tags(.pullRequestInfo))
    func aSpentGraphQLWindowBacksThePollOff() async throws {
        let clock = TestClock()
        // REST is healthy throughout — the two are billed from separate budgets, so only the
        // signals query is refused here.
        let host = try signalsPollingHost(
            signals: .graphQLError("API rate limit exceeded", type: "RATE_LIMITED")
        )
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        let consumer = Task {
            for await _ in stream {}
        }
        defer { consumer.cancel() }

        await letThePollRun()
        // The first poll asks, is refused, and starts waiting out the window the host named.
        await pollOnce(clock)
        let asked = host.calls.value.count { $0.names("mergeStateStatus") }

        await pollOnce(clock)

        // Still waiting: polling into a spent window is the one way to earn a longer one, and the
        // rate limit reaches the loop's backoff whichever leg saw it (ADR-006).
        #expect(host.calls.value.count { $0.names("mergeStateStatus") } == asked)
        // The read the review opened with, and the poll that was refused.
        #expect(asked == 2)
    }

    @Test("A signals query that simply fails costs the card its signals and stops nothing",
          .tags(.pullRequestInfo))
    func aRefusedSignalsQueryKeepsThePollRunning() async throws {
        let clock = TestClock()
        let host = try signalsPollingHost(signals: .graphQLError("Something went wrong"))
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        let results = LockIsolated<[Result<ChangeSet, any Error>]>([])
        let consumer = Task {
            for await result in stream {
                results.withValue { $0.append(result) }
            }
        }
        defer { consumer.cancel() }

        await letThePollRun()
        await pollOnce(clock)
        await pollOnce(clock)

        // The read the review opened with, both polls, and the re-read the first one asked for —
        // it carries no ETag yet, so it is a 200. Nothing waited, and the second poll's refusal
        // fired nothing at all: a signals query that fails is swallowed.
        #expect(host.calls.value.count { $0.names("mergeStateStatus") } == 4)
        #expect(results.value.count == 1)
        #expect(try results.value.first?.get().pullRequest?.signals == nil)
    }

    @Test("A secondary rate limit names only how long to wait, and the poll waits it out too")
    func aRetryAfterAlsoBacksOff() async throws {
        let clock = TestClock()
        let host = try gitHubHost { call in
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list([GitHubFixtures.file("a.swift", patch: patch)]))
            }
            if call.path.contains("/graphql") {
                return .graphQL(GitHubFixtures.viewedStates([]))
            }
            // GitHub's abuse detection: no counter, no reset, only "come back in an hour".
            if call.headers["If-None-Match"] != nil {
                return .failure(
                    403,
                    message: "You have exceeded a secondary rate limit",
                    headers: ["Retry-After": "3600"]
                )
            }
            return .json(GitHubFixtures.pullRequest(), headers: ["ETag": "\"tag\""])
        }
        let stream = withDependencies {
            $0.continuousClock = clock
        } operation: {
            GitHubPullRequest.changes(
                context: .lines(3),
                range: .all,
                overlay: MarkOverlay(),
                cache: BlobCache(),
                api: { host.api }
            )
        }

        let consumer = Task {
            for await _ in stream {}
        }
        defer { consumer.cancel() }

        await letThePollRun()
        // Two polls: the first stores the ETag, the second is refused and starts the wait.
        await pollOnce(clock)
        await pollOnce(clock)
        let asked = host.calls.value.count { $0.path.hasSuffix("/pulls/41") }

        await pollOnce(clock)

        // Still waiting: a secondary limit polled into is the one way to earn a longer one.
        #expect(host.calls.value.count { $0.path.hasSuffix("/pulls/41") } == asked)
        // The read the review opened with, the first poll, the re-read its 200 asked for, and the
        // poll that was refused — and nothing after it.
        #expect(asked == 4)
    }

    // MARK: - Fixtures

    private var patch: String {
        """
        @@ -1,3 +1,3 @@
         one
        -two
        +TWO
         three
        """
    }

    /// A healthy pull request whose signals query answers `signals` and nothing else. The diff leg
    /// answers 304 to every conditional read, so what the poll does is the other leg's alone.
    private func signalsPollingHost(signals: GitHubAnswer) throws -> GitHubHost {
        try gitHubHost { call in
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list([GitHubFixtures.file("a.swift", patch: patch)]))
            }
            if call.path.contains("/graphql") {
                if call.body.contains("viewerViewedState") { return .graphQL(GitHubFixtures.viewedStates([])) }
                if call.body.contains("reviewThreads") { return .graphQL(GitHubFixtures.reviewThreads([])) }
                return signals
            }
            if call.headers["If-None-Match"] != nil {
                return GitHubAnswer(status: 304, body: "", headers: ["ETag": "\"tag\""])
            }
            return .json(GitHubFixtures.pullRequest(), headers: ["ETag": "\"tag\""])
        }
    }

    private func pollingHost(
        files: @escaping @Sendable () -> [String],
        notModified: Bool = false
    ) throws -> GitHubHost {
        try gitHubHost { call in
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list(files()))
            }
            if call.path.contains("/graphql") {
                return .graphQL(GitHubFixtures.viewedStates([]))
            }
            if notModified, call.headers["If-None-Match"] != nil {
                return GitHubAnswer(status: 304, body: "", headers: ["ETag": "\"tag\""])
            }
            return .json(GitHubFixtures.pullRequest(), headers: ["ETag": "\"tag\""])
        }
    }
}

/// The stream and its poll run on tasks of their own, so a test has to give the scheduler a turn
/// before asserting on what they did — or deliberately did not — do.
private func letThePollRun() async {
    for _ in 0..<10 {
        await Task.yield()
    }
    try? await Task.sleep(for: .milliseconds(20))
}

/// One poll and whatever it triggered: the interval, then the coalescing window the re-read waits
/// out.
private func pollOnce(_ clock: TestClock<Duration>) async {
    await clock.advance(by: GitHubPullRequest.pollInterval)
    await letThePollRun()
    await clock.advance(by: .milliseconds(200))
    await letThePollRun()
}
