import Foundation
import Network

/// One TCP connection to the listener with every byte under the test's control: URLSession will not
/// send a chunked body on request, a forged `Host`, or two requests in one write.
actor RawHTTPClient {
    struct Response: Equatable {
        let status: Int
        let headers: [String: String]
        let body: String
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static let queue = DispatchQueue(label: "ReviewMCPTests.RawHTTPClient")

    private let connection: NWConnection
    private var buffer = Data()

    private init(connection: NWConnection) {
        self.connection = connection
    }

    static func connect(to port: UInt16) async throws -> RawHTTPClient {
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any, using: .tcp)
        let (states, continuation) = AsyncStream.makeStream(of: NWConnection.State.self)
        connection.stateUpdateHandler = { continuation.yield($0) }
        connection.start(queue: queue)
        for await state in states {
            switch state {
            case .ready:
                connection.stateUpdateHandler = nil
                return RawHTTPClient(connection: connection)

            case let .failed(error), let .waiting(error):
                connection.cancel()
                throw Failure(description: "could not connect to 127.0.0.1:\(port): \(error)")

            case .cancelled:
                throw Failure(description: "cancelled while connecting")

            default:
                continue
            }
        }
        throw Failure(description: "the connection ended before it was ready")
    }

    func send(_ text: String) async {
        await withCheckedContinuation { continuation in
            connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in continuation.resume() })
        }
    }

    /// The next complete response, read by its `Content-Length`.
    func response() async throws -> Response {
        while true {
            if let response = try takeResponse() {
                return response
            }
            guard let chunk = await receive() else {
                throw Failure(description: "the connection closed before a whole response arrived: \(buffer.count) bytes")
            }
            buffer.append(chunk)
        }
    }

    /// Whether the server closes the connection, discarding whatever it still sends first.
    func isClosedByServer() async -> Bool {
        while await receive() != nil {}
        return true
    }

    func close() {
        connection.cancel()
    }

    private func takeResponse() throws -> Response? {
        guard let end = buffer.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else {
            throw Failure(description: "the response head is not UTF-8")
        }
        let lines = head.components(separatedBy: "\r\n")
        guard let status = lines[0].split(separator: " ").dropFirst().first.flatMap({ Int($0) }) else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = headers["content-length"].flatMap { Int($0) } ?? 0
        let total = end.upperBound - buffer.startIndex + length
        guard buffer.count >= total else { return nil }
        guard let body = String(data: buffer[end.upperBound..<buffer.startIndex + total], encoding: .utf8) else {
            throw Failure(description: "the response body is not UTF-8")
        }
        buffer = Data(buffer.dropFirst(total))
        return Response(status: status, headers: headers, body: body)
    }

    private func receive() async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, error in
                continuation.resume(returning: error == nil ? data : nil)
            }
        }
    }
}
