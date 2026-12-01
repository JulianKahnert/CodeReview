import Dependencies
import DependenciesMacros
import Foundation

/// The reviewer's grants to folders on disk, persisted so a relaunch can resume one without
/// asking again (ADR-011). The one client above the seam that knows a security scope exists —
/// `LaunchFeature` grants and resumes, `AppFeature` releases, `SettingsFeature` grants the
/// DerivedData folder the same way — and the bookmark behind a `GrantID` is opaque bytes to
/// everything but the live implementation (`ReviewAdapterLocal`).
@DependencyClient
public struct WorkingTreeGrants: Sendable {
    /// Grants `chosen`, walking for what else the review needs unless `supporting` already
    /// answers it.
    ///
    /// Called once per ask: with `supporting` absent, this is the walk `LaunchFeature.repositoryOpened`
    /// makes; called again with it present, it is `repositoryRootGranted` closing the two-step
    /// flow the walk asked for — the same call either way, so nothing above the seam has a
    /// second way to take a grant.
    public var grant: @Sendable (_ chosen: URL, _ supporting: URL?) async -> GrantOutcome = { _, _ in .refused }
    /// Grants `chosen` directly, with no walk — for a Settings role (DerivedData, a gitconfig
    /// file) that addresses exactly the folder or file the panel returned, never a repository
    /// toplevel above it. `nil` when the system will not mint a bookmark for it.
    public var grantDirectly: @Sendable (_ chosen: URL) async -> GrantID?
    /// The folder a grant addresses, for a chooser row or a Settings label. `nil` for an id
    /// nothing in the store answers to.
    public var label: @Sendable (_ grant: GrantID) -> String?
    /// Re-takes an already-granted folder's scope — the resume half of opening a chooser row.
    /// `false` is "nothing to resume": a bookmark that no longer resolves is a folder that was
    /// moved or deleted.
    public var hold: @Sendable (_ grant: GrantID) -> Bool = { _ in false }
    /// Gives back what ``grant`` or ``hold`` took. Balanced per grant: a review replaced takes
    /// the next hold before this releases the last one.
    public var release: @Sendable (_ grant: GrantID) -> Void
    /// Which of `grants` no longer resolve — probed in the order given, taken and released once
    /// each to prove it, and dropped from the store before this answers. A grant the store no
    /// longer knows at all counts as one of them: swept once already, or never granted, looks the
    /// same from here, and either way nothing above the seam should keep pointing at it.
    public var sweep: @Sendable (_ grants: [GrantID]) async -> Set<GrantID> = { _ in [] }
    /// Every grant the store currently holds — the full-store sweep's own source (ADR-011), so a
    /// grant with no recents row of its own, DerivedData's, is swept along with the rest.
    public var allStoredGrants: @Sendable () async -> [GrantID] = { [] }
    /// Names the Xcode project `o` opens `grant`'s files in — `chosen` the repository itself
    /// clears a name already given.
    public var nameTarget: @Sendable (_ grant: GrantID, _ chosen: URL) -> Void
    /// The project named for `grant`, prefilling the choose-panel with it. Its only purpose: the
    /// panel opened at the last choice rather than blank, exactly as it did before this grant
    /// lived in its own store — read here rather than derived above the seam, so nothing above it
    /// resolves a grant to a path to get there.
    public var xcodeProject: @Sendable (_ grant: GrantID) -> URL?
    /// The GitHub owner of the repository `grant` addresses, read from its `origin` — `nil` where
    /// there is no such remote, or it is on another host. What the chooser's owner filter files it under.
    public var gitHubOwner: @Sendable (_ grant: GrantID) async -> String? = { _ in nil }
}

/// What one more panel has to grant before a review can open, in the two shapes that differ in
/// **what the review then opens** — which is why one answer cannot be a bare `URL` — or the
/// grant taken whole.
public enum GrantOutcome: Sendable, Equatable {
    case granted(GrantID)
    /// The repository's toplevel, above a folder chosen inside it. The review opens *there*:
    /// every path in its diff is relative to the toplevel.
    case needsRootAbove(at: URL)
    /// The repository a linked worktree — or a submodule, which has the identical shape — keeps
    /// its git data in. The review still opens at the folder the reviewer **chose**: its files
    /// are its own, and this grant only reaches the metadata behind them.
    case needsMainRepository(at: URL)
    /// The folder is not a file URL, or the system would not mint a bookmark for it at all.
    case refused
}

extension WorkingTreeGrants: TestDependencyKey {
    /// A grant is a fact about the machine, not the reducer — a test injects `.liveValue` or
    /// scripts `WorkingTreeGrants.scripted(...)`. The silent/loud endpoint split is ADR-011's.
    public static let testValue: Self = {
        var value = Self()
        value.sweep = { _ in [] }
        value.allStoredGrants = { [] }
        value.release = { _ in }
        value.gitHubOwner = { _ in nil }
        return value
    }()
}

extension DependencyValues {
    public var workingTreeGrants: WorkingTreeGrants {
        get { self[WorkingTreeGrants.self] }
        set { self[WorkingTreeGrants.self] = newValue }
    }
}
