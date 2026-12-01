import Foundation
import Models
import Testing

@testable import ReviewUI

/// Where every row of the diff pane sits, and which row a scroll offset is standing on. The pane
/// resolves both from measured heights, so a reveal aims at a `y` and the top row is read back
/// from one — the state only ever sees the row's name (ADR-003).
@Suite("Pane layout")
struct PaneLayoutTests {
    private static let banner: CGFloat = 20
    private static let body: CGFloat = 60

    /// Two parts of three lines each, as the pane measures them: a 20 pt banner over a 60 pt body,
    /// so one line is 20 pt.
    private func layout(folding folded: Set<DiffHunk.ID> = []) -> PaneLayout {
        let rows = (0..<2).map { hunk in
            HunkContent(
                filename: "a.txt",
                hunkID: hunk,
                lineRange: "@@ -1,3 +1,3 @@",
                mark: .unviewed,
                isFolded: folded.contains(hunk),
                lines: (0..<3).map { line in
                    HunkContent.Line(
                        filename: "a.txt",
                        hunkID: hunk,
                        line: .context(line, old: line + 1, new: line + 1, "line \(line)"),
                        isViewed: false
                    )
                }
            )
        }
        return PaneLayout(
            rows: rows,
            headerHeights: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Self.banner) }),
            bodyHeights: Dictionary(uniqueKeysWithValues: rows.map { ($0.id, Self.body) })
        )
    }

    // MARK: - A row id to a rect

    @Test("A banner's frame is its own height, and its lines stand under it")
    func bannerAndLineFrames() throws {
        let layout = layout()
        let banner = try #require(layout.frame(of: rowID("h0")))
        let firstLine = try #require(layout.frame(of: rowID("h0l0")))
        let lastLine = try #require(layout.frame(of: rowID("h0l2")))
        let secondBanner = try #require(layout.frame(of: rowID("h1")))

        #expect(banner.minY == 0)
        #expect(banner.height == Self.banner)
        #expect(firstLine.minY == Self.banner)
        #expect(lastLine.minY == Self.banner + 40)
        #expect(lastLine.height == 20)
        #expect(secondBanner.minY == Self.banner + Self.body)
        #expect(layout.contentHeight == 2 * (Self.banner + Self.body))
    }

    @Test("A row the pane does not draw has no frame at all")
    func unknownRow() {
        #expect(layout().frame(of: rowID("h7")) == nil)
    }

    @Test("Folding a part lifts everything below it by that body's height")
    func foldingLiftsTheRowsBelow() throws {
        let folded = layout(folding: [0])
        let secondBanner = try #require(folded.frame(of: rowID("h1")))

        #expect(secondBanner.minY == Self.banner)
        #expect(folded.contentHeight == 2 * Self.banner + Self.body)
    }

    // MARK: - A scroll offset back to a row id

    @Test("The row at an offset is the banner inside it, else the line the offset falls in")
    func rowAtContentY() {
        let layout = layout()

        #expect(layout.rowID(atContentY: 0) == rowID("h0"))
        #expect(layout.rowID(atContentY: 10) == rowID("h0"))
        #expect(layout.rowID(atContentY: Self.banner) == rowID("h0l0"))
        #expect(layout.rowID(atContentY: Self.banner + 41) == rowID("h0l2"))
        // The boundary belongs to the line that starts there, not to the one that ends.
        #expect(layout.rowID(atContentY: Self.banner + 40) == rowID("h0l2"))
        #expect(layout.rowID(atContentY: Self.banner + Self.body) == rowID("h1"))
    }

    @Test("Past either end the pane is standing on the first or the last row")
    func offsetsOutsideTheContent() {
        let layout = layout()

        #expect(layout.rowID(atContentY: -40) == rowID("h0"))
        #expect(layout.rowID(atContentY: 10_000) == rowID("h1l2"))
    }

    @Test("A folded part draws no lines, so its banner is what an offset inside it lands on")
    func foldedPartHasNoLines() {
        let folded = layout(folding: [0])

        #expect(folded.rowID(atContentY: 10) == rowID("h0"))
        #expect(folded.rowID(atContentY: Self.banner) == rowID("h1"))
    }

    @Test("An unmeasured pane answers with its first row rather than with nothing")
    func nothingMeasuredYet() {
        let unmeasured = PaneLayout(
            rows: [HunkContent(filename: "a.txt", hunkID: 0, lineRange: "@@ -1,3 +1,3 @@", mark: .unviewed)],
            headerHeights: [:],
            bodyHeights: [:]
        )

        #expect(unmeasured.contentHeight == 0)
        #expect(unmeasured.rowID(atContentY: 0) == rowID("h0"))
        #expect(unmeasured.frame(of: rowID("h0")) == .zero)
    }
}
