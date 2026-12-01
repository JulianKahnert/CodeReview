import Dependencies
import DependenciesTestSupport
import Foundation
import Models
import Testing

@testable import ReviewMCP

/// The whole server over a real loopback socket: listener, SDK and tool catalog together, the way
/// Claude Code meets them. Every case binds port 0, so none of them touches 17234.
@Suite("MCP server over a socket", .tags(.mcpTools), .dependencies {
    $0.gitHubTokenStore.read = { "token" }
    $0.continuousClock = TestClock()
})
struct MCPServerTests {
    private static let initialize = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},\
        "clientInfo":{"name":"test","version":"1"}}}
        """
    private static let initialized = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
    private static let listTools = #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#
    private static let reviewList = #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"review_list","arguments":{}}}"#

    private struct Running {
        let server: MCPServer
        let router: MCPRouter
        let port: UInt16
    }

    private func running(_ body: (Running) async throws -> Void) async throws {
        let router = MCPRouter()
        let server = MCPServer(port: 0, router: router)
        guard case let .listening(port) = await server.setEnabled(true) else {
            Issue.record("the server did not start: \(server.status())")
            return
        }
        do {
            try await body(Running(server: server, router: router, port: port))
        } catch {
            _ = await server.setEnabled(false)
            throw error
        }
        _ = await server.setEnabled(false)
    }

    private func post(
        _ body: String,
        port: UInt16,
        host: String? = nil,
        path: String = "/mcp",
        headers: [String] = []
    ) -> String {
        let lines = [
            "POST \(path) HTTP/1.1",
            "Host: \(host ?? "127.0.0.1:\(port)")",
            "Content-Type: application/json",
            "Accept: application/json, text/event-stream",
            "Content-Length: \(body.utf8.count)"
        ] + headers
        return lines.joined(separator: "\r\n") + "\r\n\r\n" + body
    }

    /// One request on a fresh connection.
    private func exchange(_ request: String, port: UInt16) async throws -> RawHTTPClient.Response {
        let client = try await RawHTTPClient.connect(to: port)
        await client.send(request)
        let response = try await client.response()
        await client.close()
        return response
    }

    private func json(_ text: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    // MARK: - The protocol

    @Test("initialize succeeds every time, on one keep-alive connection, because each request gets its own server")
    func initializeTwice() async throws {
        try await running { running in
            let client = try await RawHTTPClient.connect(to: running.port)
            for _ in 1...2 {
                await client.send(post(Self.initialize, port: running.port))
                let response = try await client.response()

                #expect(response.status == 200)
                let result = try #require(try json(response.body)["result"] as? [String: Any])
                let info = try #require(result["serverInfo"] as? [String: Any])
                #expect(info["name"] as? String == "codereview")
                #expect(result["instructions"] is String)
            }
            await client.close()
        }
    }

    @Test("URLSession, which Claude Code's HTTP stack resembles, gets the same answer")
    func urlSession() async throws {
        try await running { running in
            var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:\(running.port)/mcp")))
            request.httpMethod = "POST"
            request.httpBody = Data(Self.initialize.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")

            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)

            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            #expect(String(data: data, encoding: .utf8)?.contains("codereview") == true)
        }
    }

    @Test("The initialized notification is accepted without a body")
    func initializedNotification() async throws {
        try await running { running in
            let response = try await exchange(post(Self.initialized, port: running.port), port: running.port)

            #expect(response.status == 202)
            #expect(response.body.isEmpty)
        }
    }

    @Test("tools/list names the seven tools with the annotations the surface promises")
    func toolsList() async throws {
        try await running { running in
            let response = try await exchange(post(Self.listTools, port: running.port), port: running.port)

            let result = try #require(try json(response.body)["result"] as? [String: Any])
            let tools = try #require(result["tools"] as? [[String: Any]])
            #expect(tools.compactMap { $0["name"] as? String } == [
                "review_list", "review_open", "changes_list", "comments_list", "comment_add", "comment_update", "comment_remove"
            ])
            let annotations = Dictionary(uniqueKeysWithValues: tools.map {
                ($0["name"] as? String ?? "", $0["annotations"] as? [String: Bool] ?? [:])
            })
            #expect(annotations["review_list"]?["readOnlyHint"] == true)
            #expect(annotations["comment_remove"]?["destructiveHint"] == true)
            #expect(annotations["comment_update"]?["idempotentHint"] == true)
            #expect(annotations.values.allSatisfy { $0["openWorldHint"] == false })
            #expect(tools.allSatisfy { ($0["inputSchema"] as? [String: Any])?["type"] as? String == "object" })
        }
    }

    @Test("tools/call reaches the window that shows the review and carries its answer back")
    func toolsCall() async throws {
        try await running { running in
            let locator = try #require(PullRequestLocator(owner: "octo", repository: "widget", number: 7))
            let requests = running.router.requests(showing: .pullRequest(locator))
            let window = Task {
                for await request in requests {
                    request.answer(.described(MCPReviewSummary(review: request.review, title: "Add the server", head: "abc123")))
                }
            }
            defer { window.cancel() }

            let response = try await exchange(post(Self.reviewList, port: running.port), port: running.port)

            let result = try #require(try json(response.body)["result"] as? [String: Any])
            let content = try #require((result["content"] as? [[String: Any]])?.first)
            #expect(content["text"] as? String == #"{"reviews":[{"head":"abc123","review":"https://github.com/octo/widget/pull/7","title":"Add the server"}]}"#)
            #expect(result["isError"] as? Bool != true)
        }
    }

    @Test("A tool that cannot do what it was asked answers with isError, not an HTTP error")
    func toolsCallError() async throws {
        try await running { running in
            let body = #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"changes_list","arguments":{"review":"/Users/me/repo"}}}"#

            let response = try await exchange(post(body, port: running.port), port: running.port)

            #expect(response.status == 200)
            let result = try #require(try json(response.body)["result"] as? [String: Any])
            #expect(result["isError"] as? Bool == true)
        }
    }

    // MARK: - What the server refuses

    @Test("An Origin that is not loopback is a 403, and a Host that is not is a 421")
    func dnsRebindingProtection() async throws {
        try await running { running in
            let origin = try await exchange(
                post(Self.initialize, port: running.port, headers: ["Origin: https://evil.example"]),
                port: running.port
            )
            let host = try await exchange(
                post(Self.initialize, port: running.port, host: "evil.example:\(running.port)"),
                port: running.port
            )
            let loopback = try await exchange(
                post(Self.initialize, port: running.port, headers: ["Origin: http://127.0.0.1:\(running.port)"]),
                port: running.port
            )

            #expect(origin.status == 403)
            #expect(host.status == 421)
            #expect(loopback.status == 200)
        }
    }

    @Test("A GET is a 405: the server starts no stream of its own")
    func getIsNotAllowed() async throws {
        try await running { running in
            let get = "GET /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(running.port)\r\nAccept: text/event-stream\r\n\r\n"

            let response = try await exchange(get, port: running.port)

            #expect(response.status == 405)
        }
    }

    @Test("Another path is a 404, and a query on /mcp is ignored")
    func paths() async throws {
        try await running { running in
            let elsewhere = try await exchange(post(Self.initialize, port: running.port, path: "/other"), port: running.port)
            let withQuery = try await exchange(post(Self.initialize, port: running.port, path: "/mcp?x=1"), port: running.port)

            #expect(elsewhere.status == 404)
            #expect(withQuery.status == 200)
        }
    }

    @Test("A protocol revision the SDK does not know is a 400, which is how Claude Code learns to fall back")
    func unsupportedProtocolVersion() async throws {
        try await running { running in
            let body = #"{"jsonrpc":"2.0","id":1,"method":"server/discover"}"#

            let response = try await exchange(
                post(body, port: running.port, headers: ["MCP-Protocol-Version: 2026-07-28"]),
                port: running.port
            )

            #expect(response.status == 400)
            #expect(response.body.contains("Unsupported protocol version"))
        }
    }

    @Test("A chunked body is a 411 and the connection closes behind it")
    func chunkedBody() async throws {
        try await running { running in
            let client = try await RawHTTPClient.connect(to: running.port)
            await client.send("""
                POST /mcp HTTP/1.1\r
                Host: 127.0.0.1:\(running.port)\r
                Transfer-Encoding: chunked\r
                \r
                0\r
                \r

                """)

            let response = try await client.response()

            #expect(response.status == 411)
            #expect(response.headers["connection"] == "close")
            #expect(await client.isClosedByServer())
        }
    }

    @Test("A body over 4 MiB is a 413 from its header alone")
    func oversizedBody() async throws {
        try await running { running in
            let request = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(running.port)\r\nContent-Length: 4194305\r\n\r\n"

            let response = try await exchange(request, port: running.port)

            #expect(response.status == 413)
        }
    }

    // MARK: - The connection

    @Test("Two requests in one write are answered in order")
    func pipelining() async throws {
        try await running { running in
            let client = try await RawHTTPClient.connect(to: running.port)
            await client.send(post(Self.listTools, port: running.port) + post(Self.initialized, port: running.port))

            let first = try await client.response()
            let second = try await client.response()

            #expect(first.status == 200)
            #expect(first.body.contains("review_list"))
            #expect(second.status == 202)
            await client.close()
        }
    }

    @Test("Connection: close is honoured after the answer")
    func connectionClose() async throws {
        try await running { running in
            let client = try await RawHTTPClient.connect(to: running.port)
            await client.send(post(Self.initialize, port: running.port, headers: ["Connection: close"]))

            let response = try await client.response()

            #expect(response.status == 200)
            #expect(response.headers["connection"] == "close")
            #expect(await client.isClosedByServer())
        }
    }

    // MARK: - Switching it on and off

    @Test("Switching off stops the listener and drops what is connected; switching on again rebinds the port")
    func lifecycle() async throws {
        let router = MCPRouter()
        let server = MCPServer(port: 0, router: router)
        #expect(server.status() == .off)

        let status = await server.setEnabled(true)
        guard case let .listening(port) = status else {
            Issue.record("the server did not start: \(status)")
            return
        }
        #expect(server.status() == status)
        #expect(await server.setEnabled(true) == status)

        let client = try await RawHTTPClient.connect(to: port)
        #expect(await server.setEnabled(false) == .off)
        #expect(server.status() == .off)
        #expect(await client.isClosedByServer())
        await #expect(throws: RawHTTPClient.Failure.self) { _ = try await RawHTTPClient.connect(to: port) }

        let again = MCPServer(port: port, router: router)
        #expect(await again.setEnabled(true) == .listening(port: port))
        _ = await again.setEnabled(false)
    }

    @Test("Switching off while a call waits for a window drops the connection under it")
    func switchOffMidRequest() async throws {
        let router = MCPRouter()
        let server = MCPServer(port: 0, router: router)
        guard case let .listening(port) = await server.setEnabled(true) else {
            Issue.record("the server did not start")
            return
        }
        let locator = try #require(PullRequestLocator(owner: "octo", repository: "widget", number: 7))
        var window = router.requests(showing: .pullRequest(locator)).makeAsyncIterator()
        let client = try await RawHTTPClient.connect(to: port)
        await client.send(post(Self.reviewList, port: port))
        let waiting = await window.next()

        _ = await server.setEnabled(false)

        #expect(await client.isClosedByServer())
        // The abandoned call is answered so its handler can finish; nothing is left to read it.
        waiting?.answer(.refused("late"))
    }

    /// A port that was free a moment ago, so a test can bind the same number twice in a row.
    private func freePort() async throws -> UInt16 {
        let probe = MCPServer(port: 0, router: MCPRouter())
        guard case let .listening(port) = await probe.setEnabled(true) else { throw RawHTTPClient.Failure(description: "no free port") }
        _ = await probe.setEnabled(false)
        return port
    }

    @Test("A switch-off whose caller gives up still frees the port before the next switch-on binds it")
    func cancelledSwitchOffStillFreesThePort() async throws {
        let port = try await freePort()
        let server = MCPServer(port: port, router: MCPRouter())
        #expect(await server.setEnabled(true) == .listening(port: port))

        let off = Task { await server.setEnabled(false) }
        off.cancel()
        _ = await off.value
        let switchedOn = await server.setEnabled(true)

        #expect(switchedOn == .listening(port: port))
        _ = await server.setEnabled(false)
    }

    @Test("A switch-on while another is still binding answers with where that one ended, not with off")
    func concurrentSwitchOns() async throws {
        let server = MCPServer(port: 0, router: MCPRouter())

        async let first = server.setEnabled(true)
        async let second = server.setEnabled(true)
        let (one, two) = await (first, second)

        guard case .listening = one else {
            Issue.record("the server did not start: \(one)")
            return
        }
        #expect(two == one)
        _ = await server.setEnabled(false)
    }

    @Test("Status updates start with what the server is doing and follow every change after")
    func statusUpdates() async throws {
        let server = MCPServer(port: 0, router: MCPRouter())
        var updates = server.statusUpdates().makeAsyncIterator()
        #expect(await updates.next() == .off)

        let switchedOn = await server.setEnabled(true)
        #expect(await updates.next() == switchedOn)
        _ = await server.setEnabled(false)
        #expect(await updates.next() == .off)
    }

    @Test("A listener that dies after it was ready reports why, and stops holding the port")
    func listenerLostAfterReady() async throws {
        let listener = HTTPListener()
        let reasons = AsyncStream.makeStream(of: String.self)
        let port = try await listener.start(
            port: 0,
            handler: { _, _ in HTTPMessage.Response(status: 200) },
            onLost: { reason in reasons.continuation.yield(reason) }
        )

        await listener.lost(.posix(.ENETDOWN))

        var iterator = reasons.stream.makeAsyncIterator()
        #expect(await iterator.next() == "Network is down")
        await #expect(throws: RawHTTPClient.Failure.self) { _ = try await RawHTTPClient.connect(to: port) }
    }

    @Test("A port another listener holds is a failure that names the port, and the next try can succeed")
    func portInUse() async throws {
        let router = MCPRouter()
        let first = MCPServer(port: 0, router: router)
        guard case let .listening(port) = await first.setEnabled(true) else {
            Issue.record("the first server did not start")
            return
        }
        let second = MCPServer(port: port, router: router)

        let refused = await second.setEnabled(true)

        #expect(refused == .failed(reason: "Port \(port) is in use by another app."))
        #expect(second.status() == refused)

        _ = await first.setEnabled(false)
        #expect(await second.setEnabled(true) == .listening(port: port))
        _ = await second.setEnabled(false)
    }
}
