/// What the diff pane has to bring into view, resolved in the state like every other value a
/// pane renders (ADR-003): the row, and how far the pane may move to show it.
public struct DiffReveal: Equatable, Sendable {
    /// A `HunkContent.id` — a banner, the separator that opens a sub-hunk, or a line row.
    public let rowID: String
    public let placement: Placement

    /// The two ways a row is brought into view, and the difference is what kind of motion
    /// asked for it (ADR-003).
    public enum Placement: Equatable, Sendable {
        /// The row goes to the pane's top edge whatever that costs. A hunk step is a step
        /// through the *review*, and its first lines have to be the first thing read (ADR-003).
        case topEdge
        /// The pane moves as little as makes the row visible — not at all while it already is.
        /// Every editor's cursor: it walks the page that is on screen, and only reaching an
        /// edge scrolls (ADR-003).
        case nearestEdge
    }
}

#if DEBUG
extension DiffReveal.Placement: CustomStringConvertible {
    public var description: String {
        switch self {
        case .topEdge: "topEdge"
        case .nearestEdge: "nearestEdge"
        }
    }
}
#endif
