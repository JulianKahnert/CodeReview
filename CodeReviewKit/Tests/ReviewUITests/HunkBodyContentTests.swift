import Models
import SwiftUI
import Testing

@testable import ReviewUI

/// What a hunk's body is made of before any of it is drawn: the one attributed text the pane
/// selects across, and the gutter row that stands beside each of its lines.
@Suite("Hunk body content")
struct HunkBodyContentTests {
    private static let colors = Theme.resolved(for: .light).colors

    /// Every scalar Core Text starts a paragraph on. Only the separators between lines may be one,
    /// or the body holds a row its gutter has none for.
    private static let rowBreaks: Set<Unicode.Scalar> = ["\u{0A}", "\u{0C}", "\u{0D}", "\u{85}", "\u{2028}", "\u{2029}"]

    private func rowBreakCount(in text: AttributedString) -> Int {
        String(text.characters).unicodeScalars.count { Self.rowBreaks.contains($0) }
    }

    private static let lines: [DiffLine] = [
        .context(0, old: 11, new: 12, "@MainActor struct Greeting {"),
        .removal(1, old: 12, "    let name = \"old\""),
        .addition(2, new: 13, "    let name = \"new\""),
        .noNewline(3)
    ]

    private func part(
        commentedLines: Set<DiffLine.ID> = [],
        draftedLines: Set<DiffLine.ID> = [],
        resolvedLines: Set<DiffLine.ID> = [],
        lines: [DiffLine] = HunkBodyContentTests.lines
    ) -> HunkContent {
        HunkContent(
            filename: "a.txt",
            hunkID: 0,
            lineRange: "@@ -11,3 +12,3 @@",
            mark: .unviewed,
            lines: lines.map { line in
                HunkContent.Line(
                    filename: "a.txt",
                    hunkID: 0,
                    line: line,
                    isViewed: false,
                    commentCount: commentedLines.union(draftedLines).union(resolvedLines).contains(line.id) ? 1 : 0,
                    hasDraft: draftedLines.contains(line.id),
                    commentsResolved: resolvedLines.contains(line.id)
                )
            }
        )
    }

    // MARK: - One text per hunk

    @Test("The body is one text holding every line, in order, with no line lost", .tags(.codeCopy))
    func oneTextPerHunk() {
        let input = Self.colors.codeInput(for: part().lines)

        #expect(input.lineCount == Self.lines.count)
        #expect(String(input.text.characters).split(separator: "\n", omittingEmptySubsequences: false)
            == Self.lines.map { Substring($0.text) })
    }

    @Test("Only a change carries a row tint, keyed by the line's own index")
    func tintsOnChangesOnly() {
        let input = Self.colors.codeInput(for: part().lines)

        #expect(input.lineBackgrounds == [
            1: Self.colors.lineBackground(for: .removal),
            2: Self.colors.lineBackground(for: .addition)
        ])
    }

    @Test("A hunk ending in a blank line still has one text row per gutter row", .tags(.codeCopy))
    func aBlankLastLineIsStillALine() {
        let blankAtTheEnd = part(lines: [
            .context(0, old: 1, new: 1, "let name = \"x\""),
            .addition(1, new: 2, "")
        ])
        let input = Self.colors.codeInput(for: blankAtTheEnd.lines)

        // The text ends in the separator of a line with nothing on it, which `CodeView.Input`
        // would otherwise drop along with the row it stands for.
        #expect(input.lineCount == blankAtTheEnd.lines.count)
        #expect(input.lineCount == Self.colors.gutter(for: blankAtTheEnd.lines).rows.count)
    }

    @Test("A CRLF file keeps one row per line, and so does anything else that breaks a row", .tags(.codeCopy))
    func nothingInsideALineStartsARow() {
        // git keeps a CRLF file's trailing `\r` in the line's own text, and U+2028 stands for
        // every other scalar Core Text would break on.
        let broken = part(lines: [
            .context(0, old: 1, new: 1, "context\r"),
            .removal(1, old: 2, "old\r"),
            .addition(2, new: 2, "new\u{2028}text\r")
        ])
        let input = Self.colors.codeInput(for: broken.lines)

        #expect(input.lineCount == broken.lines.count)
        #expect(input.lineCount == Self.colors.gutter(for: broken.lines).rows.count)
        // Only the separators are left, and each of them is the one this producer wrote.
        #expect(rowBreakCount(in: input.text) == broken.lines.count - 1)
        #expect(String(input.text.characters).unicodeScalars.count { $0 == "\u{0A}" } == broken.lines.count - 1)
        // The substitute is one UTF-16 unit, as every scalar it replaced was, so the token and
        // emphasis offsets still land where the lexer measured them.
        #expect(String(input.text.characters).utf16.count == broken.lines.map(\.line.text.utf16.count).reduce(0, +) + 2)
    }

    @Test("A part that resolved to no lines is an empty text and an empty gutter")
    func emptyPart() {
        let part = part(lines: [])

        #expect(String(Self.colors.codeInput(for: part.lines).text.characters).isEmpty)
        #expect(Self.colors.gutter(for: part.lines).rows.isEmpty)
    }

    // MARK: - One gutter row per line

    @Test("Every line has a gutter row carrying its numbers and its darker change tone")
    func gutterRows() {
        let rows = Self.colors.gutter(for: part().lines).rows

        #expect(rows.count == Self.lines.count)
        #expect(rows.map(\.oldNumber) == [11, 12, nil, nil])
        #expect(rows.map(\.newNumber) == [12, nil, 13, nil])
        #expect(rows.map(\.background) == [
            nil,
            Self.colors.gutterBackground(for: .removal),
            Self.colors.gutterBackground(for: .addition),
            nil
        ])
    }

    @Test("A commented line's row carries the marker colour, a drafted one the draft's")
    func commentMarkers() {
        let rows = Self.colors.gutter(for: part(commentedLines: [0], draftedLines: [2]).lines).rows

        #expect(rows.map(\.comment?.color) == [
            Self.colors.commentMarker(hasDraft: false),
            nil,
            Self.colors.commentMarker(hasDraft: true),
            nil
        ])
    }

    @Test("A line whose threads are all resolved carries the resolved marker", .tags(.reviewComments))
    func resolvedCommentMarker() {
        let rows = Self.colors.gutter(for: part(commentedLines: [0], resolvedLines: [2]).lines).rows

        #expect(rows.map(\.comment?.isResolved) == [false, nil, true, nil])
    }

    @Test("git's no-newline line has no numbers and no tone of its own")
    func noNewlineLine() throws {
        let row = try #require(Self.colors.gutter(for: part().lines).rows.last)

        #expect(row.oldNumber == nil)
        #expect(row.newNumber == nil)
        #expect(row.background == nil)
    }

    // MARK: - The gutter's own columns

    @Test("Every row is the same width, so the code starts at one x on every line")
    func fixedWidthRows() {
        let gutter = Self.colors.gutter(for: part().lines)
        let widths = Set(gutter.rows.indices.map { gutter.text(forRow: $0).count })

        #expect(widths == [gutter.widthTemplate.count])
        // The template reserves the columns in digits: trailing whitespace may not count toward
        // a `Text`'s width, a run of `0` always does.
        #expect(gutter.widthTemplate.allSatisfy { $0 == "0" })
    }

    @Test("A column no line uses is dropped rather than left blank")
    func unusedColumnIsDropped() {
        let additionsOnly = Self.colors.gutter(for: part(lines: [
            .addition(0, new: 1, "one"),
            .addition(1, new: 2, "two")
        ]).lines)

        #expect(additionsOnly.text(forRow: 0) == "  1" + String(repeating: " ", count: 4))
        #expect(additionsOnly.symbolSlot.lowerBound == 3)
    }

    @Test("The bubble is painted inside the slot the mouse can click", .tags(.codeCopy))
    func theGlyphLandsInsideItsClickableSlot() {
        for gutter in [Self.colors.gutter(for: part().lines), Self.colors.gutter(for: part(lines: [
            .addition(0, new: 1, "one")
        ]).lines)] {
            #expect(gutter.symbolSlot.contains(gutter.symbolColumn))
        }
    }
}
