import SwiftUI

/// What stands beside each line of a `CodeView.Input`: an old and a new line number, either of
/// which may be blank, the darker change tone behind them, and the colour of the bubble where a
/// comment hangs on the line. Row `i` belongs to line `i`.
///
/// Every row's text is laid out once here rather than on demand: the canvas asks for all of them
/// on every frame, and a width derived per row rescanned the whole hunk per row (#171).
struct CodeGutter: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        var oldNumber: Int?
        var newNumber: Int?
        /// `nil` on a line that is not a change — the theme's `.clear` would paint a row for nothing.
        var background: Color?
        /// The line's comment marker; `nil` where no thread hangs on the line.
        var comment: Marker?
    }

    /// A commented line's bubble: its colour, the draft's included, and whether every thread under
    /// it is resolved — which swaps the glyph and fades it back, so a settled remark does not read
    /// as one still to answer.
    struct Marker: Hashable, Sendable {
        var color: Color
        var isResolved = false
    }

    let rows: [Row]
    /// One row as fixed-width text, e.g. `"  36  12    "`: every row has the same character count,
    /// so in a monospaced font the columns line up and the code starts at the same x on every line.
    private let rowTexts: [String]
    /// What a row past `rows` reads as, and what the geometry below is measured from.
    private let blankText: String
    /// Reserves the gutter's width in the code's own font. Digits rather than spaces on purpose:
    /// trailing whitespace may not count toward a `Text`'s width, a run of `0` always does.
    let widthTemplate: String

    init(rows: [Row]) {
        self.rows = rows
        let oldDigits = Self.digits(of: rows, in: \.oldNumber)
        let newDigits = Self.digits(of: rows, in: \.newNumber)
        rowTexts = rows.map { Self.text(of: $0, oldDigits: oldDigits, newDigits: newDigits) }
        blankText = Self.text(of: Row(), oldDigits: oldDigits, newDigits: newDigits)
        widthTemplate = String(repeating: "0", count: blankText.count)
    }

    func text(forRow index: Int) -> String {
        rowTexts.indices.contains(index) ? rowTexts[index] : blankText
    }

    /// Where a commented row's symbol is drawn, in characters from the gutter's leading edge.
    var symbolColumn: Int { symbolSlot.lowerBound + Self.symbolInset }

    /// The slot the symbol sits in: the glyph is drawn one character into it, and the whole slot
    /// is what the mouse may click.
    var symbolSlot: Range<Int> {
        let start = blankText.count - Self.symbolSlotWidth
        return start..<(start + Self.symbolSlotWidth)
    }
}

private extension CodeGutter {
    // The comment symbol's slot right of the numbers: one blank, two characters for the symbol —
    // about twice as wide as a monospaced advance — and one blank before the code starts.
    static let symbolInset = 1
    static let symbolSlotWidth = 4

    /// Digits of the widest number in a column; a column no row uses has zero width and is dropped.
    static func digits(of rows: [Row], in column: KeyPath<Row, Int?>) -> Int {
        guard let widest = rows.compactMap({ $0[keyPath: column] }).max() else { return 0 }
        return String(widest).count
    }

    /// The line numbers of one row, right-aligned, e.g. `"  36  12"`, then the symbol's slot.
    static func text(of row: Row, oldDigits: Int, newDigits: Int) -> String {
        func column(_ number: Int?, digits: Int) -> String {
            guard digits > 0 else { return "" }
            let text = number.map { String($0) } ?? ""
            return String(repeating: " ", count: digits - text.count) + text
        }
        let columns = [
            column(row.oldNumber, digits: oldDigits),
            column(row.newNumber, digits: newDigits)
        ].filter { !$0.isEmpty }
        return "  " + columns.joined(separator: "  ") + String(repeating: " ", count: symbolSlotWidth)
    }
}
