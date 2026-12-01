import Foundation

/// How a pull request is named wherever this app has two lines for it — the window and the
/// clipboard card, so the two cannot answer the question differently.
///
/// The rule is title else address, and the address never appears twice: it is the line beneath only
/// where the line above is not already it.
public struct PullRequestNaming: Equatable, Sendable {
    /// The line that names the review, and empty only while a title is on its way.
    public let title: String
    /// The address under it, and `nil` where the naming line already is the address.
    public let subtitle: String?
    /// Whether a title is still expected. The placeholder's own wording belongs to the view
    /// — this only says one is coming.
    public let isAwaitingTitle: Bool

    public init(title: String?, address: String, isAwaitingTitle: Bool = false) {
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.title = title
            self.subtitle = address
            // An answered title is not awaiting one.
            self.isAwaitingTitle = false
        } else if isAwaitingTitle {
            self.title = ""
            self.subtitle = address
            self.isAwaitingTitle = true
        } else {
            self.title = address
            self.subtitle = nil
            self.isAwaitingTitle = false
        }
    }
}
