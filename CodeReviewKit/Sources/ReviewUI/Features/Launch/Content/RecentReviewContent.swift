import Foundation
import Models

/// One row of the chooser's **Recent** group, resolved: `RecentReview` decides what a row *is*, the
/// state decides what it says, and the view only lays it out (one level up from the panes).
public struct RecentReviewContent: Identifiable, Equatable, Sendable {
    /// The entry's own id, which is also what the list selects by and what a click sends back.
    public let id: RecentReview.ID
    /// Dated by when it was last opened.
    public let row: ChooserRowContent

    /// What picking this row selects. Resolved here for the reason the row's own text is: which
    /// section a row belongs to is a fact about the row, not something the list should work out.
    public var selection: ChooserSelection { .recent(id) }

    public init(id: RecentReview.ID, row: ChooserRowContent) {
        self.id = id
        self.row = row
    }
}

extension RecentReview {
    /// The pull request this row addresses, and `nil` for a working tree — what the chooser asks
    /// the host about, and what it keys the answer by.
    var pullRequestURL: URL? {
        guard case let .pullRequest(locator) = ref else { return nil }
        return locator.webURL
    }

    /// This entry as the chooser lists it. `facts` is what the host answered about it, where the
    /// chooser managed to ask at all.
    func content(facts: PullRequestFacts?) -> RecentReviewContent {
        switch ref {
        case .workingTree:
            let folder = URL(filePath: label, directoryHint: .isDirectory)
            let parent = folder.deletingLastPathComponent().path(percentEncoded: false)
            return RecentReviewContent(id: id, row: ChooserRowContent(
                label: folder.lastPathComponent,
                // Sandboxed, `~` is the container and this abbreviates nothing — it hands the path
                // back unchanged, which is the fallback this would want anyway.
                detail: .folder((parent as NSString).abbreviatingWithTildeInPath),
                bar: .local,
                date: lastOpened
            ))

        case let .pullRequest(locator):
            return RecentReviewContent(id: id, row: ChooserRowContent(
                label: locator.rowLabel,
                title: facts.flatMap { ChooserRowContent.shownTitle($0.title) },
                detail: facts.map { .pullRequest($0.state, base: $0.baseBranch.isEmpty ? nil : $0.baseBranch) }
                    ?? .repository("\(locator.owner)/\(locator.repository)"),
                bar: facts.map { .state($0.state) } ?? .unknown,
                date: lastOpened
            ))
        }
    }
}
