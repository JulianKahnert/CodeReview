import Foundation

/// An opaque receipt for a granted folder — never a path, never a bookmark. Only
/// `ReviewAdapterLocal` can resolve one back to something that opens; everywhere else it is just
/// a value to hold and compare.
///
/// `RawRepresentable` so `@Shared(.appStorage(...))` can hold one directly (ADR-004's grant
/// store) — the raw string is still opaque to everything but the store that minted it.
public struct GrantID: Hashable, Sendable, Codable, RawRepresentable {
    public let rawValue: String

    public init() {
        rawValue = UUID().uuidString
    }

    public init?(rawValue: String) {
        self.rawValue = rawValue
    }
}

/// What one review is addressed by. A working tree names a *grant*, never a path — under the
/// sandbox a path grants nothing (ADR-011) — and a pull request names its own page, which is both
/// its address and its identity.
///
/// Capabilities (``isPullRequest``, ``availableVerdicts``) derive from the case, never from a URL
/// sniff, an optional closure, or a throw: every reducer that once branched on
/// `repository.isFileURL` now switches on this instead.
public enum ReviewRef: Hashable, Sendable, Codable {
    case workingTree(GrantID)
    case pullRequest(PullRequestLocator)

    public var isPullRequest: Bool {
        switch self {
        case .pullRequest: true
        case .workingTree: false
        }
    }
}

extension ReviewRef {
    /// Which verdicts `⌘⏎` may offer. A pull request accepts all three; a working tree's own
    /// reviewer is its author, and approve is its one terminal act — concluding commits the index
    /// (the conclude ADR) — with nobody to reject or comment to.
    public var availableVerdicts: [ReviewVerdict] {
        switch self {
        case .pullRequest: ReviewVerdict.allCases
        case .workingTree: [.approve]
        }
    }

    /// The verdict the overlay starts on. A pull request starts on *Comment*, the one verdict that
    /// cannot go out wordless, so a double `⌘⏎` never approves anything; a working tree has only
    /// *Approve* (the commit), which its own empty-message refusal already guards.
    public var defaultVerdict: ReviewVerdict {
        switch self {
        case .pullRequest: .comment
        case .workingTree: .approve
        }
    }
}
