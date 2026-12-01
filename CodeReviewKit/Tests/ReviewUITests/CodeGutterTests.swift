import SwiftUI
import Testing

@testable import ReviewUI

/// The gutter's geometry, asserted as the strings it hands the canvas. It used to derive all of
/// this per row, per frame — the widest number rescanned for every line of the hunk, which is what
/// made a big file's scroll hitch (#171). These are the answers that refactor may not change.
@Suite("Code gutter")
struct CodeGutterTests {
    private func gutter(_ pairs: [(Int?, Int?)]) -> CodeGutter {
        CodeGutter(rows: pairs.map { CodeGutter.Row(oldNumber: $0.0, newNumber: $0.1) })
    }

    // MARK: - The columns

    @Test("Both columns are as wide as their widest number, on every row")
    func theColumnsTakeTheirWidestNumber() {
        let gutter = gutter([(9, 100), (10, 1000)])

        #expect(gutter.text(forRow: 0) == "   9   100    ")
        #expect(gutter.text(forRow: 1) == "  10  1000    ")
    }

    @Test("A row missing one number keeps the other column's width as blanks")
    func aMissingNumberLeavesItsColumnBlank() {
        let gutter = gutter([(12, nil), (nil, 13)])

        #expect(gutter.text(forRow: 0) == "  12        ")
        #expect(gutter.text(forRow: 1) == "      13    ")
    }

    @Test("A column no row uses is dropped rather than padded")
    func anUnusedColumnIsDropped() {
        let added = gutter([(nil, 1), (nil, 2)])

        #expect(added.text(forRow: 0) == "  1    ")
    }

    @Test("Every row has the same character count")
    func everyRowIsTheSameWidth() {
        let gutter = gutter([(1, 1000), (nil, 1001), (999, nil)])
        let widths = Set(gutter.rows.indices.map { gutter.text(forRow: $0).count })

        #expect(widths.count == 1)
    }

    @Test("An index past the rows reads as a blank row of the same width")
    func anIndexPastTheRowsIsBlank() {
        let gutter = gutter([(1, 2)])

        #expect(gutter.text(forRow: 7).count == gutter.text(forRow: 0).count)
        #expect(gutter.text(forRow: 7).allSatisfy { $0 == " " })
    }

    // MARK: - The symbol's slot

    @Test("The symbol sits one character into the slot that follows the numbers")
    func theSymbolFollowsTheNumbers() {
        let gutter = gutter([(9, 100)])

        #expect(gutter.symbolSlot.lowerBound == 8)
        #expect(gutter.symbolColumn == 9)
        #expect(gutter.symbolSlot == 8..<12)
    }

    @Test("The width template is as wide as a row, in digits")
    func theTemplateMatchesARow() {
        let gutter = gutter([(9, 100), (10, 1000)])

        #expect(gutter.widthTemplate == String(repeating: "0", count: gutter.text(forRow: 0).count))
    }

    // MARK: - Two gutters over the same rows agree

    @Test("Equality follows the rows, and the values derived from them come along")
    func equalRowsMakeEqualGutters() {
        let overEqualRows = [gutter([(1, 2), (nil, 3)]), gutter([(1, 2), (nil, 3)])]

        #expect(overEqualRows[0] == overEqualRows[1])
        #expect(gutter([(1, 2)]) != gutter([(1, 20)]))
    }
}
