import Dependencies
import DependenciesMacros
import Foundation

/// The GitHub CLI, asked for the credential it is already holding (*Set up a GitHub token*).
///
/// Its own client rather than a corner of `GitHubTokenStore`: what `gh` answers is a *source* of a
/// token, and the store stays the one place a token is kept. The prompt copies the answer into the
/// Keychain like any pasted one — `gh`'s own lifecycle is undocumented, so a reference to it could
/// not be relied on, and a later `gh auth logout` reads here as a revoked token would.
///
/// The token never reaches a message, an error or a log: only `gh`'s stderr does, and only when
/// there was no token to have.
@DependencyClient
public struct GitHubCLI: Sendable {
    /// Whether there is a `gh` this app can actually run. `false` is the answer that keeps the
    /// prompt exactly as it was, so a missing CLI is never a dead button.
    public var probe: @Sendable () async -> Bool = { false }
    /// What `gh auth token` printed. Throws with `gh`'s own sentence when it had none — that is
    /// the message that says which account is logged out.
    public var token: @Sendable () async throws -> String
}

/// Unimplemented by default, so a test that reaches the CLI without scripting it fails loudly
/// rather than shelling out to the developer's own `gh`.
extension GitHubCLI: TestDependencyKey {
    public static let testValue = Self()
}

extension DependencyValues {
    public var gitHubCLI: GitHubCLI {
        get { self[GitHubCLI.self] }
        set { self[GitHubCLI.self] = newValue }
    }
}

extension GitHubCLI {
    /// Named here rather than only in `ReviewAdapterGitHub`'s error messages: the prompt (`ReviewUI`)
    /// shows the reviewer the same command it failed to run.
    public static let command = "gh auth token"
}
