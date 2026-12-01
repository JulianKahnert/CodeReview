import Dependencies
import DependenciesMacros
import Foundation

/// The Settings switch that lets Claude Code reach the app, and what it reports back. A listening port is the
/// reviewer's decision, so launch only restores a switch they already turned on (ADR-014).
@DependencyClient
public struct MCPServerControl: Sendable {
    public var setEnabled: @Sendable (_ enabled: Bool) async -> MCPServerStatus = { _ in .off }
    public var status: @Sendable () -> MCPServerStatus = { .off }
    /// The current status, then every change to it — a start still binding, or a listener that died.
    public var statusUpdates: @Sendable () -> AsyncStream<MCPServerStatus> = { AsyncStream { $0.finish() } }

    /// Claude Code has no discovery, so the line Settings shows has to name one port.
    public static let port: UInt16 = 17234
    public static let enabledKey = "claudeCodeServerEnabled"
    public static let commandLine = "claude mcp add --transport http codereview http://127.0.0.1:\(port)/mcp --scope user"
}

public enum MCPServerStatus: Equatable, Sendable {
    case off
    case listening(port: UInt16)
    case failed(reason: String)
}

extension MCPServerControl: TestDependencyKey {
    public static let testValue = Self()
}

extension DependencyValues {
    public var mcpServerControl: MCPServerControl {
        get { self[MCPServerControl.self] }
        set { self[MCPServerControl.self] = newValue }
    }
}
