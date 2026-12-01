import Dependencies
import DependenciesMacros
import Foundation

/// Where the pull-request implementation gets its credential, and the only thing in this app that
/// touches one.
///
/// Its own client rather than a corner of `ReviewAdapter`: the prompt that asks for a token has
/// to read and write it without going through the seam, and a store that can be scripted is what
/// keeps the Keychain out of every test that reviews a pull request.
///
/// The token never reaches a message, an error or a JSON dump — the failures the live
/// implementation (`ReviewAdapterGitHub`) throws carry the Keychain's status code and nothing of
/// the item's data.
@DependencyClient
public struct GitHubTokenStore: Sendable {
    /// `nil` when there is none, which the seam turns into `ReviewError.unauthorized` on its
    /// first call and the app into the prompt.
    public var read: @Sendable () throws -> String?
    /// Saved to the Keychain, always: an environment variable belongs to the process that set it,
    /// so writing there would lose the token the moment the app quits.
    public var save: @Sendable (_ token: String) throws -> Void
    public var delete: @Sendable () throws -> Void
}

/// Unimplemented by default, so a test that reaches the store without scripting it fails loudly
/// rather than reading — or writing — the developer's own Keychain.
extension GitHubTokenStore: TestDependencyKey {
    public static let testValue = Self()
}

extension DependencyValues {
    public var gitHubTokenStore: GitHubTokenStore {
        get { self[GitHubTokenStore.self] }
        set { self[GitHubTokenStore.self] = newValue }
    }
}
