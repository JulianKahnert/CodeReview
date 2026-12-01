import Testing

@testable import ReviewUI

/// The comparison itself, held at the seam rather than through the pane: it decides what a reviewer
/// is pointed at inside a line, and every rule it follows — word atoms, the rewrite floor, the
/// bounds against a pathological line — is a choice that has to stay checkable.
@Suite("Intra-line diff")
struct IntralineDiffTests {
    @Test("One changed word is the only thing marked, on both sides", .tags(.intralineDiff))
    func oneWordChanges() {
        let ranges = IntralineDiff.ranges(removed: "let name = \"old\"", added: "let name = \"new\"")

        #expect(ranges.removed == [12..<15])
        #expect(ranges.added == [12..<15])
    }

    /// Reported from a real review. Only the spacing moves — every space before a `:` goes, and a
    /// space appears after each `,` — yet an identifier came out marked. Whitespace atoms are all
    /// the same string, so a longest-common-subsequence is free to pair the space that vanished
    /// before one colon with the space that appeared after some earlier comma. Both pairings are
    /// the same length, and the one that skips real words is as valid to the algorithm as the one
    /// that keeps them.
    @Test("Only the spacing changed, so only spacing is marked — no identifier is", .tags(.intralineDiff))
    func spacingOnlyLeavesIdentifiersAlone() {
        let removed = "start : Date?,end : Date?,friendid : Int, lastUpdate : String,pageindex : Int = 0,onlyActiv"
        let added = "start: Date?, end: Date?, friendid: Int, lastUpdate: String, pageindex: Int = 0, onlyActiv"

        let ranges = IntralineDiff.ranges(removed: removed, added: added)

        // Whatever the algorithm decides to mark, it must not point at text that is present,
        // unchanged, on both sides. Reported symptom: `friendid` was marked.
        for (side, text, spans) in [("removed", removed, ranges.removed), ("added", added, ranges.added)] {
            for span in spans {
                let marked = String(Array(text)[span.lowerBound..<span.upperBound])
                #expect(
                    marked.trimmingCharacters(in: .whitespaces).isEmpty,
                    "\(side): marked ‘\(marked)’ at \(span), but only spacing changed on this line"
                )
            }
        }
    }

    /// The case the whole feature was asked for: two lines that read identically and are not.
    /// Only the spaces that arrived are marked — the two both sides share are not a difference.
    @Test("A change of indentation alone is found and marked", .tags(.intralineDiff))
    func indentationAloneChanges() {
        let ranges = IntralineDiff.ranges(removed: "  guard x", added: "    guard x")

        #expect(ranges.removed.isEmpty)
        #expect(ranges.added == [2..<4])
    }

    /// Reported from a real review: a block moved one level deeper, and every line lit up its
    /// whole lead — the eight spaces that stayed put marked as loudly as the four that came.
    @Test("A deeper indent marks only the spaces that arrived", .tags(.intralineDiff))
    func aDeeperIndentMarksOnlyTheDelta() {
        let ranges = IntralineDiff.ranges(
            removed: "        render(scene, into: canvas)",
            added: "            render(scene, into: canvas)"
        )

        #expect(ranges.removed.isEmpty)
        #expect(ranges.added == [8..<12])
    }

    @Test("A shallower indent marks only the spaces that went", .tags(.intralineDiff))
    func aShallowerIndentMarksOnlyTheDelta() {
        let ranges = IntralineDiff.ranges(removed: "      return x", added: "  return x")

        #expect(ranges.removed == [2..<6])
        #expect(ranges.added.isEmpty)
    }

    @Test("A changed word keeps its mark when the indent moves with it", .tags(.intralineDiff))
    func indentAndWordChangeTogether() {
        let ranges = IntralineDiff.ranges(removed: "  let x = 1", added: "    let x = 2")

        #expect(ranges.removed == [10..<11])
        #expect(ranges.added == [2..<4, 12..<13])
    }

    @Test("Trailing whitespace nobody can see is marked on the side that has it", .tags(.intralineDiff))
    func trailingWhitespaceIsMarked() {
        let ranges = IntralineDiff.ranges(removed: "return x", added: "return x  ")

        #expect(ranges.removed.isEmpty)
        #expect(ranges.added == [8..<10])
    }

    @Test("A tab that became spaces is a difference like any other", .tags(.intralineDiff))
    func aTabAgainstSpacesIsADifference() {
        let ranges = IntralineDiff.ranges(removed: "a\tb", added: "a b")

        #expect(ranges.removed == [1..<2])
        #expect(ranges.added == [1..<2])
    }

    @Test("An unchanged line is marked nowhere")
    func equalLinesHaveNoDifference() {
        #expect(IntralineDiff.ranges(removed: "same", added: "same") == ([], []))
    }

    /// The rewrite floor. Both lines are indented the same way, which is true of almost every pair
    /// of code lines — so the share in common is measured over non-whitespace only.
    @Test("A line replaced outright is marked nowhere; its own tint already says so")
    func aRewriteIsNotRefined() {
        let ranges = IntralineDiff.ranges(
            removed: "        return nil",
            added: "        throw CancellationError()"
        )

        #expect(ranges.removed.isEmpty)
        #expect(ranges.added.isEmpty)
    }

    @Test("A pair that still shares most of its material is refined rather than dropped")
    func aSmallEditStaysAboveTheFloor() {
        let ranges = IntralineDiff.ranges(
            removed: "    let marker = line.first",
            added: "    let marker = line.utf8.first"
        )

        #expect(ranges.removed.isEmpty)
        #expect(ranges.added == [22..<27])
    }

    /// Two marks with a single space between them read as one change, not as confetti.
    @Test("Two differing words separated only by matched whitespace become one mark")
    func adjacentWordsJoinAcrossASpace() {
        let ranges = IntralineDiff.ranges(removed: "let a = 1", added: "var b = 1")

        #expect(ranges.removed == [0..<5])
        #expect(ranges.added == [0..<5])
    }

    /// A range that split a grapheme would hand the row a colour boundary `AttributedString` cannot
    /// honour, which is the one thing the diff pane may never do to the reviewer's text.
    @Test("Every range lands on a grapheme boundary")
    func rangesRespectGraphemes() {
        let removed = "let flag = \"🇩🇪e\u{0301}\""
        let added = "let flag = \"🇫🇷e\u{0301}\""

        let ranges = IntralineDiff.ranges(removed: removed, added: added)

        #expect(ranges.removed.isEmpty == false)
        for (text, spans) in [(removed, ranges.removed), (added, ranges.added)] {
            for span in spans {
                let lower = text.utf16.index(text.utf16.startIndex, offsetBy: span.lowerBound)
                let upper = text.utf16.index(text.utf16.startIndex, offsetBy: span.upperBound)
                #expect(lower.samePosition(in: text) != nil, "\(span) in \(text)")
                #expect(upper.samePosition(in: text) != nil, "\(span) in \(text)")
            }
        }
    }

    @Test("Ranges are sorted, disjoint and inside the line they describe")
    func rangesAreWellFormed() {
        let removed = "call(a, b, c) // one"
        let added = "call(a, x, c) // two"

        let ranges = IntralineDiff.ranges(removed: removed, added: added)

        for (text, spans) in [(removed, ranges.removed), (added, ranges.added)] {
            #expect(spans.isEmpty == false)
            #expect(spans.allSatisfy { $0.lowerBound < $0.upperBound && $0.upperBound <= text.utf16.count })
            #expect(zip(spans, spans.dropFirst()).allSatisfy { $0.upperBound < $1.lowerBound })
        }
    }

    /// The bound against pathological input. A generated line past the cap is not compared at all,
    /// and a long line whose middles are past the token cap costs one table it never builds.
    @Test("A line longer than the cap is not compared")
    func anEnormousLineIsSkipped() {
        let long = String(repeating: "x", count: 5_000)

        #expect(IntralineDiff.ranges(removed: long, added: long + "y") == ([], []))
    }

    @Test("Two long lines with nothing in common cost no quadratic table and no marks")
    func nothingInCommonIsBounded() {
        let removed = (0..<400).map { "alpha\($0)" }.joined(separator: " ")
        let added = (0..<400).map { "omega\($0 + 9_000)" }.joined(separator: " ")

        let ranges = IntralineDiff.ranges(removed: removed, added: added)

        #expect(ranges.removed.isEmpty)
        #expect(ranges.added.isEmpty)
    }

    /// The common case at length: the prefix and suffix trim leave a middle of two tokens, so the
    /// table is never large however long the line is.
    @Test("A long line with one changed word is still refined to that word")
    func aLongLineIsStillRefined() {
        let words = (0..<300).map { "word\($0)" }
        let removed = words.joined(separator: " ")
        let added = words.enumerated().map { $0.offset == 150 ? "swapped" : $0.element }.joined(separator: " ")

        let ranges = IntralineDiff.ranges(removed: removed, added: added)

        #expect(ranges.added.count == 1)
        // ASCII throughout, so a UTF-16 offset is a character offset and the mark can be read back.
        #expect(ranges.removed.map { String(Array(removed)[$0]) } == ["word150"])
        #expect(ranges.added.map { String(Array(added)[$0]) } == ["swapped"])
    }
}
