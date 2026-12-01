import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// The transport: what goes out on every request, how a page loop ends, and what each refusal the
/// host can give becomes. Scripted end to end — a test that needed a token would be a test nobody
/// could run.
@Suite("GitHub transport")
struct GitHubAPITests {
    @Test("Every request carries the credential, the media type and the pinned API version")
    func requestsAreShaped() async throws {
        let host = try gitHubHost { _ in .json(GitHubFixtures.pullRequest()) }

        _ = try await host.api.pullRequest()

        let call = try #require(host.calls.value.first)
        #expect(call.method == "GET")
        #expect(call.path == "/repos/octo/review/pulls/41")
        #expect(call.headers["Authorization"] == "Bearer scripted-token")
        #expect(call.headers["Accept"] == "application/vnd.github+json")
        // Pinned, so a new default on GitHub's side cannot change the shapes this app decodes.
        #expect(call.headers["X-GitHub-Api-Version"] == "2022-11-28")
        #expect(call.headers["If-None-Match"] == nil)
    }

    @Test("The file list is paged until the host stops filling a page")
    func theFileListIsPaged() async throws {
        let full = (1...100).map { GitHubFixtures.file("file\($0).swift") }
        let host = try gitHubHost { call in
            // `?page=1&`, not `page=1`: the latter is also a substring of `per_page=100`.
            call.path.contains("?page=1&")
                ? .json(GitHubFixtures.list(full))
                : .json(GitHubFixtures.list([GitHubFixtures.file("last.swift")]))
        }

        let entries = try await host.api.allFiles(upTo: 101)

        #expect(entries.count == 101)
        #expect(host.paths == [
            "/repos/octo/review/pulls/41/files?page=1&per_page=100",
            "/repos/octo/review/pulls/41/files?page=2&per_page=100"
        ])
    }

    @Test("A page that stops short of the pull request's own count is where the list ends")
    func aShortPageEndsTheLoop() async throws {
        let host = try gitHubHost { _ in .json(GitHubFixtures.list([GitHubFixtures.file("a.swift")])) }

        // 700 changed files, one handed over: the loop stops at the short page rather than asking
        // for seven more.
        let entries = try await host.api.allFiles(upTo: 700)

        #expect(entries.count == 1)
        #expect(host.calls.value.count == 1)
    }

    @Test("The pages after the first go out together, not one after another")
    func laterPagesGoOutTogether() async throws {
        // Seven pages: the first proves the count, the other six have nothing to wait for.
        let gate = PageGate(expecting: 6)
        let full = (1...100).map { GitHubFixtures.file("f\($0).swift") }
        let api = GitHubAPI(locator: try gitHubLocator(), token: "scripted-token") { request in
            let query = request.url?.query() ?? ""
            if !query.contains("page=1&") {
                // Each later page blocks until *all* of them have been asked for. A serial loop
                // can never get past the first one, so the test finishing at all is the claim —
                // and the gate lets go on its own so that failure is an assertion, not a hang.
                await gate.arriveAndWait()
            }
            let url = try #require(request.url)
            let response = try #require(
                HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])
            )
            return (Data(GitHubFixtures.list(full).utf8), response)
        }

        let watchdog = Task { await gate.releaseAfterGivingUp() }
        let entries = try await api.allFiles(upTo: 700)
        watchdog.cancel()

        #expect(await gate.everyoneArrived, "the later pages were awaited one at a time")
        #expect(entries.count == 700)
    }

    @Test("An ETag is echoed, and a 304 answers with no pull request at all")
    func theETagIsEchoed() async throws {
        let host = try gitHubHost { call in
            call.headers["If-None-Match"] == nil
                ? .json(GitHubFixtures.pullRequest(), headers: ["ETag": "\"first\""])
                : .init(status: 304, body: "", headers: [:])
        }

        let first = try await host.api.pullRequest()
        #expect(first.pullRequest != nil)
        #expect(first.etag == "\"first\"")

        let second = try await host.api.pullRequest(ifNoneMatch: first.etag)
        // Nothing changed, and it cost no rate limit: that is what makes a fifteen-second poll
        // affordable.
        #expect(second.pullRequest == nil)
        #expect(second.etag == "\"first\"")
        #expect(host.calls.value.last?.headers["If-None-Match"] == "\"first\"")
    }

    @Test("A 401 is a missing credential, whatever the body says")
    func unauthorizedIsMapped() async throws {
        let host = try gitHubHost { _ in .failure(401, message: "Bad credentials") }

        await #expect(throws: ReviewError.unauthorized(host: "github.com")) {
            try await host.api.pullRequest()
        }
    }

    @Test("A spent rate limit carries the moment it reopens")
    func rateLimitIsMapped() async throws {
        let reset = 1_800_000_000.0
        let host = try gitHubHost { _ in
            .failure(
                403,
                message: "API rate limit exceeded",
                headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "\(Int(reset))"]
            )
        }

        await #expect(throws: ReviewError.rateLimited(resumesAt: Date(timeIntervalSince1970: reset))) {
            try await host.api.pullRequest()
        }
    }

    @Test(
        "A secondary limit says only how long to wait, and that is still a rate limit",
        arguments: [403, 429]
    )
    func retryAfterIsRateLimiting(status: Int) async throws {
        // GitHub's abuse detection spends no primary quota, so it sends no counter and no reset —
        // only `Retry-After`. Read as an ordinary refusal it would be retried straight into a longer
        // block.
        let host = try gitHubHost { _ in
            .failure(status, message: "You have exceeded a secondary rate limit", headers: ["Retry-After": "60"])
        }

        let error = await #expect(throws: ReviewError.self) {
            try await host.api.pullRequest()
        }

        guard case let .rateLimited(resumesAt) = try #require(error) else {
            Issue.record("the refusal was \(String(describing: error)) rather than a rate limit")
            return
        }
        // Relative to now, because the header is: within the second it took to get here.
        let seconds = try #require(resumesAt).timeIntervalSinceNow
        #expect(seconds > 55 && seconds <= 60)
    }

    @Test("GraphQL reports the rate limit inside a 200, and that is a rate limit too")
    func graphQLRateLimitingIsMapped() async throws {
        let host = try gitHubHost { _ in .graphQLError("API rate limit exceeded", type: "RATE_LIMITED") }

        // No window named, so there is none to carry — the poll falls back on its own backoff.
        await #expect(throws: ReviewError.rateLimited(resumesAt: nil)) {
            try await host.api.node()
        }
    }

    @Test("The viewed states are paged until the host stops offering a cursor")
    func viewedStatesFollowTheCursor() async throws {
        let host = try gitHubHost { call in
            call.body.contains("\"after\":\"CURSOR\"")
                ? .graphQL(GitHubFixtures.viewedStates([(path: "b.swift", state: "UNVIEWED")]))
                : .graphQL(GitHubFixtures.viewedStates([(path: "a.swift", state: "VIEWED")], nextCursor: "CURSOR"))
        }

        let states = try await host.api.viewedStates()

        // Stopping at the first page would show a reviewer's own ticks as unticked past file 100.
        #expect(states == ["a.swift": .viewed, "b.swift": .unviewed])
        #expect(host.calls.value.count == 2)
        #expect(host.calls.value.first?.body.contains("\"after\":null") == true)
        #expect(host.calls.value.last?.body.contains("\"after\":\"CURSOR\"") == true)
    }

    @Test("A 403 that is not about the rate limit stays the host's own refusal")
    func aPlainForbiddenIsNotRateLimiting() async throws {
        let host = try gitHubHost { _ in .failure(403, message: "Resource not accessible by personal access token") }

        await #expect(
            throws: ReviewError.commandFailed(
                command: "GET pulls/41",
                status: 403,
                message: "Resource not accessible by personal access token"
            )
        ) {
            try await host.api.pullRequest()
        }
    }

    @Test("A comparison whose base is gone refuses with the host's message and its status")
    func aMissingBaseIsA404() async throws {
        let host = try gitHubHost { _ in .failure(404, message: "No commit found for SHA: old") }

        await #expect(
            throws: ReviewError.commandFailed(
                command: "GET compare/old...new",
                status: 404,
                message: "No commit found for SHA: old"
            )
        ) {
            try await host.api.comparison(base: "old", head: "new")
        }
    }

    @Test("A GraphQL answer that carries errors is a failure, 200 or not")
    func graphQLErrorsAreFailures() async throws {
        let host = try gitHubHost { _ in .graphQLError("Could not resolve to a node with the global id") }

        await #expect(
            throws: ReviewError.commandFailed(
                command: "POST /graphql pullRequest",
                status: 200,
                message: "Could not resolve to a node with the global id"
            )
        ) {
            try await host.api.node()
        }
    }

    @Test("A file too large for the contents endpoint is read as a blob instead")
    func theBlobEndpointIsTheFallback() async throws {
        let content = Data("one\ntwo\n".utf8).base64EncodedString()
        let host = try gitHubHost { call in
            call.path.contains("contents")
                ? .failure(403, message: "This API returns blobs up to 1 MB in size")
                : .json("{\"content\": \"\(content)\", \"encoding\": \"base64\"}")
        }

        let blob = try await host.api.blob(path: "big.swift", at: "headsha", blob: "blobsha")

        #expect(blob.lines == ["one", "two"])
        #expect(blob.hasTrailingNewline)
        #expect(host.paths == ["/repos/octo/review/contents/big.swift?ref=headsha", "/repos/octo/review/git/blobs/blobsha"])
    }

    @Test("A refusal about the credential is not retried as a blob")
    func theFallbackIsNotTriedForEveryFailure() async throws {
        let host = try gitHubHost { _ in .failure(401, message: "Bad credentials") }

        await #expect(throws: ReviewError.unauthorized(host: "github.com")) {
            try await host.api.blob(path: "a.swift", at: "headsha", blob: "blobsha")
        }
        // One call, not two: the second would fail identically and cost another.
        #expect(host.calls.value.count == 1)
    }

    @Test("An answer in a shape this app does not read is loud rather than empty")
    func anUnreadableAnswerThrows() async throws {
        let host = try gitHubHost { _ in .json("{\"unexpected\": true}") }

        await #expect(
            throws: ReviewError.unreadableDiff(
                reason: "‘GET pulls/41’ answered in a shape this app does not read"
            )
        ) {
            try await host.api.pullRequest()
        }
    }

    @Test("The contents endpoint is asked for the bytes themselves")
    func contentsAsksForRaw() async throws {
        let host = try gitHubHost { _ in .json("one\ntwo") }

        _ = try await host.api.blob(path: "a.swift", at: "headsha", blob: nil)

        #expect(host.calls.value.first?.headers["Accept"] == "application/vnd.github.raw+json")
    }
}
