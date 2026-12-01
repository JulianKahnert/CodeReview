import Foundation

/// One row of *Your Turn* or *Waiting*, resolved for the view: what it shows, and what selecting
/// it addresses — one of the reviewer's own pull requests, or a review request.
public struct ChooserGroupRow: Identifiable, Equatable, Sendable {
    /// Which kind of row it is is a fact about the row, not the list's to work out.
    public let selection: ChooserSelection
    public let row: ChooserRowContent

    public var id: ChooserSelection { selection }

    public init(selection: ChooserSelection, row: ChooserRowContent) {
        self.selection = selection
        self.row = row
    }
}

extension OwnPullRequestContent {
    /// The same row, addressed the way every *Your Turn* and *Waiting* row is.
    var groupRow: ChooserGroupRow { ChooserGroupRow(selection: selection, row: row) }
}
