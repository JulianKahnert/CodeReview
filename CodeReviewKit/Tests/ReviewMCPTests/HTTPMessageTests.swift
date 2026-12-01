import Foundation
import Testing

@testable import ReviewMCP

/// The listener's only parser: what it accepts is what Claude Code can say, and every refusal is a
/// status line a client can read instead of a connection that just goes quiet.
@Suite("HTTP message", .tags(.mcpTools))
struct HTTPMessageTests {
    private func bytes(_ text: String) -> Data {
        Data(text.utf8)
    }

    private func post(_ body: String, headers: [String] = []) -> Data {
        let host = headers.contains { $0.lowercased().hasPrefix("host:") } ? [] : ["Host: a"]
        let lines = ["POST /mcp HTTP/1.1", "Content-Length: \(body.utf8.count)"] + host + headers
        return bytes(lines.joined(separator: "\r\n") + "\r\n\r\n" + body)
    }

    @Test("A complete request yields its method, path, headers and body, and how many bytes it used")
    func parsesACompleteRequest() throws {
        let buffer = post("{\"id\":1}", headers: ["Host: 127.0.0.1:17234", "Accept: application/json"])

        guard case let .request(request, consumed) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a request, got \(HTTPMessage.parse(buffer))")
            return
        }

        #expect(request.method == "POST")
        #expect(request.path == "/mcp")
        #expect(request.body == bytes("{\"id\":1}"))
        #expect(request.header("host") == "127.0.0.1:17234")
        #expect(consumed == buffer.count)
    }

    @Test("Header names are found whatever case the client wrote them in")
    func headerLookupIsCaseInsensitive() throws {
        let buffer = post("", headers: ["MCP-Protocol-Version: 2025-11-25"])

        guard case let .request(request, _) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a request")
            return
        }

        #expect(request.header("mcp-protocol-version") == "2025-11-25")
        #expect(request.header("Mcp-Protocol-Version") == "2025-11-25")
        #expect(request.header("Origin") == nil)
    }

    @Test("A request line's query stays on the path for the endpoint to ignore")
    func keepsTheQuery() {
        let buffer = bytes("GET /mcp?x=1 HTTP/1.1\r\nHost: a\r\n\r\n")

        guard case let .request(request, _) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a request")
            return
        }

        #expect(request.method == "GET")
        #expect(request.path == "/mcp?x=1")
    }

    @Test("A request without Content-Length has an empty body")
    func missingContentLengthIsAnEmptyBody() {
        let buffer = bytes("GET /mcp HTTP/1.1\r\nHost: a\r\n\r\n")

        guard case let .request(request, consumed) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a request")
            return
        }

        #expect(request.body.isEmpty)
        #expect(consumed == buffer.count)
    }

    @Test("Every prefix of a request short of its last byte is incomplete, never a refusal")
    func splitRequestsWait() {
        let whole = post("{\"id\":1}", headers: ["Host: a"])

        for length in 0..<whole.count {
            #expect(isIncomplete(HTTPMessage.parse(whole.prefix(length))), "prefix of \(length) bytes")
        }
    }

    private func isIncomplete(_ parse: HTTPMessage.Parse) -> Bool {
        if case .incomplete = parse { return true }
        return false
    }

    @Test("A body still arriving names the whole request's size, so the listener reads on without parsing again")
    func incompleteBodyNamesItsSize() {
        let whole = post("{\"id\":1}")
        let head = whole.count - 8

        #expect(HTTPMessage.parse(whole.prefix(head - 1)) == .incomplete(awaiting: nil))
        #expect(HTTPMessage.parse(whole.prefix(head + 3)) == .incomplete(awaiting: whole.count))
    }

    @Test("A request without Host is a 400: HTTP/1.1 requires it, and the loopback check reads it")
    func missingHost() {
        let buffer = bytes("POST /mcp HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}")

        guard case let .refused(status, _) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a refusal")
            return
        }
        #expect(status == 400)
    }

    @Test("Two requests in one buffer are parsed one at a time, the second one left for the next call")
    func pipelinedRequestsLeaveTheRest() throws {
        let first = post("{\"a\":1}")
        let second = post("{\"b\":2}")
        let buffer = first + second

        guard case let .request(one, consumed) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a first request")
            return
        }
        #expect(one.body == bytes("{\"a\":1}"))
        #expect(consumed == first.count)

        // A slice keeps the parent's indices; the parser has to read from where the slice starts.
        let rest = buffer.dropFirst(consumed)
        #expect(rest.startIndex != 0)
        guard case let .request(two, secondConsumed) = HTTPMessage.parse(rest) else {
            Issue.record("expected a second request")
            return
        }
        #expect(two.body == bytes("{\"b\":2}"))
        #expect(secondConsumed == second.count)
    }

    @Test(
        "A request line without exactly three parts is a 400",
        arguments: ["GET /mcp\r\n\r\n", "GET\r\n\r\n", "GET /mcp HTTP/1.1 extra\r\n\r\n", "\r\n\r\n"]
    )
    func badRequestLine(_ text: String) {
        guard case let .refused(status, _) = HTTPMessage.parse(bytes(text)) else {
            Issue.record("expected a refusal for \(text.debugDescription)")
            return
        }
        #expect(status == 400)
    }

    @Test(
        "A header line a client cannot have meant is a 400",
        arguments: [
            "no colon here",
            ": nameless",
            "Content-Length : 5",
            " folded: continuation"
        ]
    )
    func badHeaderLine(_ line: String) {
        let buffer = bytes("POST /mcp HTTP/1.1\r\n\(line)\r\n\r\n")

        guard case let .refused(status, _) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a refusal for \(line.debugDescription)")
            return
        }
        #expect(status == 400)
    }

    @Test("A request head that is not UTF-8 is a 400, not a request with replacement characters in it")
    func headThatIsNotUTF8() {
        var buffer = bytes("POST /mcp HTTP/1.1\r\nX-Name: caf")
        buffer.append(0xE9)
        buffer.append(bytes("\r\n\r\n"))

        guard case let .refused(status, reason) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a refusal for a head with a stray Latin-1 byte")
            return
        }
        #expect(status == 400)
        #expect(reason.contains("UTF-8"))
    }

    @Test("A Content-Length that is not a plain number is a 400", arguments: ["abc", "-1", "+5", "1.5", "5, 5", ""])
    func badContentLength(_ value: String) {
        let buffer = bytes("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: \(value)\r\n\r\n")

        guard case let .refused(status, _) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a refusal for \(value.debugDescription)")
            return
        }
        #expect(status == 400)
    }

    @Test("A chunked body is a 411: the parser reads Content-Length bytes and nothing else")
    func chunkedIsLengthRequired() {
        let buffer = bytes("POST /mcp HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n")

        guard case let .refused(status, _) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a refusal")
            return
        }
        #expect(status == 411)
    }

    @Test("Transfer-Encoding: identity is the one encoding that needs no decoding")
    func identityEncodingIsAccepted() {
        let buffer = bytes("POST /mcp HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: Identity\r\nContent-Length: 2\r\n\r\n{}")

        guard case let .request(request, _) = HTTPMessage.parse(buffer) else {
            Issue.record("expected a request")
            return
        }
        #expect(request.body == bytes("{}"))
    }

    @Test("A body over 4 MiB is refused from its header, without waiting for the bytes")
    func oversizedBody() {
        let limit = 4 * 1024 * 1024
        let atLimit = bytes("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: \(limit)\r\n\r\n")
        let overLimit = bytes("POST /mcp HTTP/1.1\r\nHost: a\r\nContent-Length: \(limit + 1)\r\n\r\n")

        #expect(HTTPMessage.parse(atLimit) == .incomplete(awaiting: atLimit.count + limit))
        guard case let .refused(status, _) = HTTPMessage.parse(overLimit) else {
            Issue.record("expected a refusal")
            return
        }
        #expect(status == 413)
    }

    @Test("A header block over 64 KiB is a 431, whether or not its end has arrived")
    func oversizedHeaders() {
        let filler = "X-Filler: " + String(repeating: "a", count: 70_000)
        let unfinished = bytes("POST /mcp HTTP/1.1\r\n\(filler)")
        let finished = bytes("POST /mcp HTTP/1.1\r\n\(filler)\r\n\r\n")

        for buffer in [unfinished, finished] {
            guard case let .refused(status, _) = HTTPMessage.parse(buffer) else {
                Issue.record("expected a refusal for \(buffer.count) bytes")
                continue
            }
            #expect(status == 431)
        }
    }

    @Test("A header block under the limit that has not ended yet is just incomplete")
    func headersStillArriving() {
        let buffer = bytes("POST /mcp HTTP/1.1\r\nX-Filler: " + String(repeating: "a", count: 60_000))

        #expect(HTTPMessage.parse(buffer) == .incomplete(awaiting: nil))
    }

    @Test("A response serializes to a status line, its headers, a Content-Length and the body")
    func serializesAResponse() throws {
        let response = HTTPMessage.Response(
            status: 404,
            headers: ["Content-Type": "text/plain"],
            body: bytes("Not here")
        )

        let text = try #require(String(data: response.serialized(), encoding: .utf8))

        #expect(text.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
        #expect(text.contains("Content-Type: text/plain\r\n"))
        #expect(text.contains("Content-Length: 8\r\n"))
        #expect(text.hasSuffix("\r\n\r\nNot here"))
    }

    @Test("A body-less response says so with Content-Length 0")
    func serializesAnEmptyBody() throws {
        let text = try #require(String(data: HTTPMessage.Response(status: 202).serialized(), encoding: .utf8))

        #expect(text.hasPrefix("HTTP/1.1 202 Accepted\r\n"))
        #expect(text.contains("Content-Length: 0\r\n"))
        #expect(text.hasSuffix("\r\n\r\n"))
    }

    @Test("A status without a phrase of its own still gets a well-formed status line")
    func unknownStatusKeepsTheLineShape() throws {
        let text = try #require(String(data: HTTPMessage.Response(status: 418).serialized(), encoding: .utf8))

        #expect(text.hasPrefix("HTTP/1.1 418 \r\n"))
    }
}
