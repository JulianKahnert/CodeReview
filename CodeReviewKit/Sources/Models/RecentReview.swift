import Foundation

/// One review the app can be pointed back at — a row of the chooser the app now opens on.
///
/// Addressed by `ref`, the same value the seam itself takes: a working tree by the reviewer's
/// *grant*, a pull request by the locator that is both its address and its identity. Never a
/// path or a bookmark of its own (ADR-004) — the grant store is the one place either lives now.
public struct RecentReview: Codable, Equatable, Identifiable, Sendable {
    public let ref: ReviewRef
    /// What the row is listed under: a working tree's full canonical path (the chooser renders
    /// only its last component), or `owner/repo #123`. Taken once, at record time, and kept
    /// rather than re-derived from the grant store on every read — a re-grant only refreshes a
    /// bookmark in place (ADR-011), so a folder renamed after it was opened must not silently
    /// relabel a row still sitting in the chooser from before the rename.
    public let label: String
    /// When this review was last opened, which is the only thing the chooser orders by.
    public let lastOpened: Date

    public init(ref: ReviewRef, label: String, lastOpened: Date) {
        self.ref = ref
        self.label = label
        self.lastOpened = lastOpened
    }

    /// One review, however often it is opened. Two entries sharing an id are the same review,
    /// which is what makes re-opening one *move* its row rather than add a second.
    public var id: String {
        switch ref {
        case let .workingTree(grant): "workingTree:\(grant.rawValue)"
        case let .pullRequest(locator): locator.webURL.absoluteString
        }
    }
}

extension RecentReview {
    /// A working tree, from the grant that was just taken for it. `label` is the caller's: the
    /// resolved path a fresh grant carries, or a resumed row's own stored label.
    package static func workingTree(grant: GrantID, label: String, at instant: Date) -> Self {
        Self(ref: .workingTree(grant), label: label, lastOpened: instant)
    }

    package static func pullRequest(_ locator: PullRequestLocator, at instant: Date) -> Self {
        Self(ref: .pullRequest(locator), label: locator.label, lastOpened: instant)
    }
}

extension [RecentReview] {
    /// How many rows the store keeps, well past what the chooser shows — reaching further back
    /// costs one file's worth of disk, and a repository reviewed months ago should still resume
    /// from its own row rather than a fresh ⌘O. Working-tree rows alone reach this far: a
    /// pull-request row past `displayLimit` is capped away at record time instead, because it
    /// could never reach the list.
    package static let storageLimit = 1000
    /// How many the chooser renders. Twenty scrolls where ten fit the column exactly, which is
    /// the trade: reaching further back in the *list* is not worth a chooser that never settles.
    package static let displayLimit = 20

    /// `entry` at the head, and anything past either limit gone.
    ///
    /// Deduplicated on ``RecentReview/id`` rather than appended to, so opening the same repository
    /// twice moves one row instead of filling the list with it — and the *new* entry wins, because
    /// its grant is the one that was just taken and the old one's label may be stale.
    ///
    /// The stored order **is** last-opened order, because every open comes through here and goes to
    /// the front. Deliberately not re-sorted by ``RecentReview/lastOpened``: `sorted(by:)` is not
    /// guaranteed stable, so two rows sharing an instant — which is every row of a test with a
    /// pinned clock — would come out in an unspecified order.
    package func recording(_ entry: RecentReview) -> Self {
        ([entry] + filter { $0.id != entry.id }).capped()
    }

    /// Without the row `id` names — what picking a review whose grant no longer resolves leaves
    /// behind. A folder that was moved or deleted must not sit in the list offering to open again.
    package func forgetting(_ id: RecentReview.ID) -> Self {
        filter { $0.id != id }
    }

    /// The two limits applied, newest first: every row up to `storageLimit`, and of those only
    /// `displayLimit` pull requests — one past it can never reach the list.
    package func capped() -> Self {
        var pullRequests = 0
        return filter { row in
            guard row.ref.isPullRequest else { return true }
            pullRequests += 1
            return pullRequests <= Self.displayLimit
        }
        .prefix(Self.storageLimit)
        .map(\.self)
    }
}
