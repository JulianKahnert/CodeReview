import Dependencies
import DependenciesMacros
import Foundation

/// Finds the Xcode project `o` should name for a repository that is somebody's local package: the
/// workspace whose resolved packages include it, read out of DerivedData.
///
/// DerivedData lies outside every review's grant, so the reviewer grants it once in Settings, the
/// same way any other folder is granted (`WorkingTreeGrants`) — `derivedData` is that grant's id,
/// resolved below the seam for the length of a scan and never above it.
@DependencyClient
public struct XcodeProjectFinder: Sendable {
    /// The workspace that consumes `repository` as a local package — the most recently opened,
    /// where several worktrees' DerivedData survives. `nil` is "nothing found": a stale grant, a
    /// wiped folder and a repository nobody consumes all leave the default in charge.
    public var find: @Sendable (_ repository: URL, _ derivedData: GrantID) -> URL?
}

extension XcodeProjectFinder: TestDependencyKey {
    public static let testValue = Self()

    #if DEBUG
    /// Silent, like `ExternalEditor`'s: a preview is never granted anything to scan.
    public static let previewValue = Self(find: { _, _ in nil })
    #endif
}

extension DependencyValues {
    public var xcodeProjectFinder: XcodeProjectFinder {
        get { self[XcodeProjectFinder.self] }
        set { self[XcodeProjectFinder.self] = newValue }
    }
}
