import Dependencies
import DependenciesMacros
import Foundation

/// What `--pr`'s bare and branch forms need from git — nothing above the seam may run git, and
/// `PullRequestResolver` (`ReviewAdapterGitHub`) does not import `ReviewAdapterLocal` any more than
/// any other adapter does, so this is how it reaches the answer without touching git itself.
@DependencyClient
public struct LocalGitInfo: Sendable {
    /// `origin`'s own address, however git spells it — `nil` where the repository has no such
    /// remote.
    public var remoteURL: @Sendable (_ named: String, _ directory: URL) async throws -> String?
    /// The branch `HEAD` is on, or `nil` on a detached head and before the first commit — neither
    /// of which names a branch a pull request could be found by.
    public var currentBranch: @Sendable (_ directory: URL) async throws -> String?
}

/// Unimplemented by default, so a test that reaches this without scripting it fails loudly rather
/// than reading the developer's own repository.
extension LocalGitInfo: TestDependencyKey {
    public static let testValue = Self()
}

extension DependencyValues {
    public var localGitInfo: LocalGitInfo {
        get { self[LocalGitInfo.self] }
        set { self[LocalGitInfo.self] = newValue }
    }
}
