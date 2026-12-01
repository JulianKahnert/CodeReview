import SwiftUI

extension CodeView {
    /// The text a code view draws, styled by its producer, plus the full-width row tints painted
    /// behind it by zero-based line index.
    public struct Input: Equatable, Sendable {
        public let text: AttributedString
        /// A diff's green and red.
        public let lineBackgrounds: [Int: Color]
        public let lineCount: Int

        public init(text: AttributedString, lineBackgrounds: [Int: Color] = [:]) {
            var text = text
            // A diff hunk's text usually ends in a newline that starts no line of its own; dropped
            // so `lineCount` stays the number of lines the tints are laid over.
            if text.unicodeScalars.last == "\n" {
                text.unicodeScalars.removeLast()
            }
            self.text = text
            self.lineBackgrounds = lineBackgrounds
            lineCount = text.unicodeScalars.count(where: { $0 == "\n" }) + 1
        }

        /// The text in at most `count` pieces, cut on line boundaries so every piece is a whole
        /// number of rows: stacked with no spacing they lay out exactly as the one text did, which
        /// is what keeps the tints and the gutter under their lines. Why it is ever cut at all is
        /// `CodeView.pieceCount(ofTextSized:lines:)`.
        public func pieces(_ count: Int) -> [AttributedString] {
            guard count > 1, lineCount > count else { return [text] }
            let rows = (lineCount + count - 1) / count
            // `to:` rather than `through:`, so the last piece always holds a row — and one row
            // more where it would otherwise hold a single line that is empty: `Text("")` is not a
            // row tall, and every row below it would stand proud of its own line.
            var cuts = Array(stride(from: rows, to: lineCount, by: rows))
            if cuts.last == lineCount - 1 {
                cuts.removeLast()
            }
            var pieces: [AttributedString] = []
            var start = text.startIndex
            var row = 0
            for index in text.characters.indices where text.characters[index] == "\n" {
                row += 1
                guard cuts.contains(row) else { continue }
                pieces.append(AttributedString(text[start..<index]))
                start = text.characters.index(after: index)
            }
            pieces.append(AttributedString(text[start...]))
            return pieces
        }
    }
}
