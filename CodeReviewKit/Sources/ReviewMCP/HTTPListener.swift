import Foundation
import Network

/// A loopback HTTP/1.1 listener: `NWListener` for the socket, `HTTPMessage` for the bytes. Many connections at once,
/// one request at a time on each, the order a keep-alive client expects its answers in (ADR-014).
actor HTTPListener {
    /// `boundPort` is the port the listener really holds, which is what a request's `Host` has to name.
    typealias Handler = @Sendable (_ request: HTTPMessage.Request, _ boundPort: UInt16) async -> HTTPMessage.Response

    struct Failure: Error, Equatable, LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    private static let queue = DispatchQueue(label: "ReviewMCP.HTTPListener")

    private var listener: NWListener?
    /// Set once the socket was bound: a failure after that is a lost listener, before it a failed start.
    private var boundPort: UInt16?
    private var onLost: (@Sendable (_ reason: String) -> Void)?
    /// Yields once the socket is really closed, which is when the port can be bound again.
    private var closed: AsyncStream<Void>?
    private var connections: [UUID: (connection: NWConnection, task: Task<Void, Never>)] = [:]

    /// Resolves once the socket is bound. Port `0` takes any free one, which is how tests avoid 17234.
    /// `onLost` hears of a listener that fails after that, once its port is free again.
    func start(
        port: UInt16,
        handler: @escaping Handler,
        onLost: @escaping @Sendable (_ reason: String) -> Void
    ) async throws -> UInt16 {
        self.onLost = onLost
        let parameters = NWParameters.tcp
        // A restart after the switch went off rebinds at once instead of waiting out TIME_WAIT.
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)

        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            // Started where it arrives: a connection cancelled before it started never closes its socket.
            connection.start(queue: Self.queue)
            Task { await self?.accept(connection, handler: handler) }
        }

        let (states, continuation) = AsyncStream.makeStream(of: NWListener.State.self)
        let (closed, closedContinuation) = AsyncStream.makeStream(of: Void.self)
        self.closed = closed
        listener.stateUpdateHandler = { [weak self] state in
            continuation.yield(state)
            switch state {
            case .cancelled:
                closedContinuation.yield()
                continuation.finish()

            case let .failed(error), let .waiting(error):
                Task { await self?.lost(error) }

            default:
                break
            }
        }
        listener.start(queue: Self.queue)

        for await state in states {
            switch state {
            case .ready:
                let bound = listener.port?.rawValue ?? port
                boundPort = bound
                return bound

            case let .failed(error), let .waiting(error):
                listener.cancel()
                self.listener = nil
                self.closed = nil
                throw Failure(reason: Self.reason(for: error, port: port))

            case .cancelled:
                self.listener = nil
                self.closed = nil
                throw Failure(reason: "The listener was stopped before it was ready.")

            case .setup:
                continue

            @unknown default:
                continue
            }
        }
        throw Failure(reason: "The listener ended before it was ready.")
    }

    /// Cancels the listener and every open connection, and returns once the port is free again; a
    /// client sees the connection drop.
    func stop() async {
        for (connection, task) in connections.values {
            task.cancel()
            connection.cancel()
        }
        connections = [:]
        boundPort = nil
        guard let listener, let closed else { return }
        self.listener = nil
        self.closed = nil
        listener.cancel()
        for await _ in closed {
            return
        }
    }

    /// A listener that failed after it was ready: closed like a switch-off, then reported.
    func lost(_ error: NWError) async {
        guard let port = boundPort else { return }
        let onLost = onLost
        await stop()
        onLost?(Self.reason(for: error, port: port))
    }

    private func accept(_ connection: NWConnection, handler: @escaping Handler) {
        guard let boundPort = listener?.port?.rawValue else {
            connection.cancel()
            return
        }
        let id = UUID()
        let task = Task { [weak self] in
            await Self.serve(connection, boundPort: boundPort, handler: handler)
            await self?.finished(id)
        }
        connections[id] = (connection, task)
    }

    private func finished(_ id: UUID) {
        connections[id] = nil
    }

    @concurrent
    private static func serve(_ connection: NWConnection, boundPort: UInt16, handler: Handler) async {
        defer { connection.cancel() }

        var buffer = Data()
        while !Task.isCancelled {
            switch HTTPMessage.parse(buffer) {
            case let .incomplete(awaiting):
                repeat {
                    guard let chunk = await receive(on: connection) else { return }
                    buffer.append(chunk)
                } while buffer.count < awaiting ?? 0

            case let .refused(status, reason):
                let headers = ["Content-Type": "text/plain; charset=utf-8", "Connection": "close"]
                _ = await send(HTTPMessage.Response(status: status, headers: headers, body: Data(reason.utf8)), on: connection)
                return

            case let .request(request, consumed):
                // The leftover of a pipelined buffer is a slice; re-based so the next parse starts at zero.
                buffer = Data(buffer.dropFirst(consumed))
                let closes = request.header("connection")?.lowercased() == "close"
                let response = await handler(request, boundPort)
                let headers = response.headers.merging(closes ? ["Connection": "close"] : [:]) { _, new in new }
                let answer = HTTPMessage.Response(status: response.status, headers: headers, body: response.body)
                guard await send(answer, on: connection), closes == false else { return }
            }
        }
    }

    /// `nil` when the peer is done or the connection broke — either way there is nothing more to read.
    private static func receive(on connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, error in
                continuation.resume(returning: error == nil ? data : nil)
            }
        }
    }

    private static func send(_ response: HTTPMessage.Response, on connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: response.serialized(), completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }

    private static func reason(for error: NWError, port: UInt16) -> String {
        guard case let .posix(code) = error else { return error.localizedDescription }
        if code == .EADDRINUSE {
            return "Port \(port) is in use by another app."
        }
        return String(cString: strerror(code.rawValue))
    }
}
