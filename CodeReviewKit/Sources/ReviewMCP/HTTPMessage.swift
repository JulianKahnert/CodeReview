import Foundation

/// The HTTP/1.1 the listener speaks, with nothing the MCP SDK has to see: `Content-Length` bodies on a keep-alive
/// connection, and a status for everything else, so a client always gets an answer it can act on.
enum HTTPMessage {
    static let maximumHeaderBytes = 64 * 1024
    static let maximumBodyBytes = 4 * 1024 * 1024

    private static let headerTerminator = Data("\r\n\r\n".utf8)

    struct Request: Equatable, Sendable {
        let method: String
        /// The request target as sent, query included.
        let path: String
        /// Names lowercased by the parser; duplicates joined with a comma, as HTTP defines them.
        let headers: [String: String]
        let body: Data

        func header(_ name: String) -> String? {
            let name = name.lowercased()
            return headers.first { $0.key.lowercased() == name }?.value
        }
    }

    struct Response: Equatable, Sendable {
        let status: Int
        let headers: [String: String]
        let body: Data

        init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
            self.status = status
            self.headers = headers
            self.body = body
        }

        /// `Content-Length` is always computed from the body, whatever `headers` says.
        func serialized() -> Data {
            var head = "HTTP/1.1 \(status) \(Self.reason(for: status))\r\n"
            for (name, value) in headers.sorted(by: { $0.key < $1.key }) where name.lowercased() != "content-length" {
                head += "\(name): \(value)\r\n"
            }
            head += "Content-Length: \(body.count)\r\n\r\n"
            return Data(head.utf8) + body
        }

        /// A table rather than `HTTPURLResponse.localizedString`, which answers in the user's language.
        private static func reason(for status: Int) -> String {
            switch status {
            case 200: "OK"
            case 202: "Accepted"
            case 400: "Bad Request"
            case 403: "Forbidden"
            case 404: "Not Found"
            case 405: "Method Not Allowed"
            case 406: "Not Acceptable"
            case 411: "Length Required"
            case 413: "Content Too Large"
            case 415: "Unsupported Media Type"
            case 421: "Misdirected Request"
            case 431: "Request Header Fields Too Large"
            case 500: "Internal Server Error"
            default: ""
            }
        }
    }

    enum Parse: Equatable {
        /// More bytes are needed before this is a request or a refusal; `awaiting` is the whole request's size once
        /// its head is in, so the listener can read on without parsing the same bytes again.
        case incomplete(awaiting: Int?)
        /// `consumed` bytes of the buffer made the request; anything after them is the next one.
        case request(Request, consumed: Int)
        case refused(status: Int, reason: String)
    }

    /// Reads one request from the front of `buffer`. Offsets are taken from `buffer.startIndex`,
    /// because the leftover of a pipelined buffer is a `Data` slice that does not start at zero.
    static func parse(_ buffer: Data) -> Parse {
        guard let terminator = buffer.firstRange(of: headerTerminator) else {
            return buffer.count > maximumHeaderBytes ? headerBlockTooLarge : .incomplete(awaiting: nil)
        }
        let headerBytes = terminator.upperBound - buffer.startIndex
        guard headerBytes <= maximumHeaderBytes else { return headerBlockTooLarge }

        guard let head = String(data: buffer[buffer.startIndex..<terminator.lowerBound], encoding: .utf8) else {
            return .refused(status: 400, reason: "The request head is not UTF-8.")
        }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty else {
            return .refused(status: 400, reason: "The request line is not “METHOD target version”.")
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else {
                return .refused(status: 400, reason: "A header line has no colon.")
            }
            let name = line[..<colon].lowercased()
            guard !name.isEmpty, !name.contains(where: \.isWhitespace) else {
                return .refused(status: 400, reason: "A header name is empty or has whitespace in it.")
            }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = headers[name].map { "\($0), \(value)" } ?? value
        }

        // The SDK's Origin/Host check passes a request with no Host, so the rebinding guard needs it here.
        guard headers["host"]?.isEmpty == false else {
            return .refused(status: 400, reason: "The request has no Host header.")
        }

        if let encoding = headers["transfer-encoding"], encoding.lowercased() != "identity" {
            return .refused(status: 411, reason: "Send the body with a Content-Length; “\(encoding)” is not supported.")
        }

        var bodyBytes = 0
        if let value = headers["content-length"] {
            guard !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }), let length = Int(value) else {
                return .refused(status: 400, reason: "Content-Length is not a number.")
            }
            guard length <= maximumBodyBytes else {
                return .refused(status: 413, reason: "The body is larger than 4 MiB.")
            }
            bodyBytes = length
        }

        let consumed = headerBytes + bodyBytes
        guard buffer.count >= consumed else { return .incomplete(awaiting: consumed) }

        let bodyStart = buffer.startIndex + headerBytes
        let request = Request(
            method: String(parts[0]),
            path: String(parts[1]),
            headers: headers,
            body: Data(buffer[bodyStart..<bodyStart + bodyBytes])
        )
        return .request(request, consumed: consumed)
    }

    private static let headerBlockTooLarge = Parse.refused(
        status: 431,
        reason: "The request headers are larger than 64 KiB."
    )
}
