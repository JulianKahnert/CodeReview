import Dependencies
import Foundation
import Models
import Synchronization

/// The listener, the endpoint and the router, switched on and off as one (ADR-014). `status` answers synchronously,
/// because Settings reads it from a reducer, so the lock guards a table the `await`s only bracket, never hold.
final class MCPServer: Sendable {
    static let shared = MCPServer()

    private struct State {
        var listener: HTTPListener?
        var status = MCPServerStatus.off
        /// The last switch, which the next one waits for.
        var lastSwitch: Task<MCPServerStatus, Never>?
        var watchers: [UUID: AsyncStream<MCPServerStatus>.Continuation] = [:]
    }

    private let state = Mutex(State())
    private let port: UInt16
    private let router: MCPRouter

    init(port: UInt16 = MCPServerControl.port, router: MCPRouter = .shared) {
        self.port = port
        self.router = router
    }

    func status() -> MCPServerStatus {
        state.withLock(\.status)
    }

    /// The current status, then every change to it, for a pane that stays open while the server starts or fails.
    func statusUpdates() -> AsyncStream<MCPServerStatus> {
        let (stream, continuation) = AsyncStream.makeStream(of: MCPServerStatus.self)
        let id = UUID()
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.watchers.removeValue(forKey: id) }
        }
        state.withLock { state in
            continuation.yield(state.status)
            state.watchers[id] = continuation
        }
        return stream
    }

    /// Each switch waits for the one before, in a task of its own: a caller that gives up cannot cut a stop short
    /// of freeing the port, and a second switch-on answers with where the first ended.
    func setEnabled(_ enabled: Bool) async -> MCPServerStatus {
        let next = state.withLock { state in
            let previous = state.lastSwitch
            let next = Task {
                _ = await previous?.value
                return enabled ? await self.start() : await self.stop()
            }
            state.lastSwitch = next
            return next
        }
        return await next.value
    }

    private func start() async -> MCPServerStatus {
        if let running = state.withLock({ $0.listener == nil ? nil : $0.status }) {
            return running
        }
        let listener = HTTPListener()
        state.withLock { $0.listener = listener }

        let endpoint = MCPEndpoint(catalog: ToolCatalog(router: router))
        do {
            let boundPort = try await listener.start(port: port) { request, boundPort in
                await endpoint.handle(request, boundPort: boundPort)
            } onLost: { [weak self, weak listener] reason in
                guard let listener else { return }
                self?.publish(.failed(reason: reason), droppingIf: listener)
            }
            return publish(.listening(port: boundPort))
        } catch {
            state.withLock { $0.listener = nil }
            return publish(.failed(reason: error.localizedDescription))
        }
    }

    private func stop() async -> MCPServerStatus {
        let listener = state.withLock { state in
            defer { state.listener = nil }
            return state.listener
        }
        await listener?.stop()
        return publish(.off)
    }

    /// `droppingIf` names a listener that died: its status counts only while it is still the one switched on.
    @discardableResult
    private func publish(_ status: MCPServerStatus, droppingIf lost: HTTPListener? = nil) -> MCPServerStatus {
        state.withLock { state in
            if let lost {
                guard state.listener === lost else { return state.status }
                state.listener = nil
            }
            guard state.status != status else { return status }
            state.status = status
            for watcher in state.watchers.values {
                watcher.yield(status)
            }
            return status
        }
    }
}

extension MCPServerControl: DependencyKey {
    public static let liveValue = Self(
        setEnabled: { await MCPServer.shared.setEnabled($0) },
        status: { MCPServer.shared.status() },
        statusUpdates: { MCPServer.shared.statusUpdates() }
    )
}

extension MCPBridge: DependencyKey {
    public static let liveValue = Self(requests: { MCPRouter.shared.requests(showing: $0) })
}

public enum ClaudeCodeLaunch {
    /// Starts the server again when the reviewer left the switch on at the last quit. It never turns
    /// anything on by itself: a listening port is the reviewer's decision.
    public static func restore() {
        guard UserDefaults.standard.bool(forKey: MCPServerControl.enabledKey) else { return }
        Task { _ = await MCPServer.shared.setEnabled(true) }
    }
}
