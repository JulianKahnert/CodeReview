import Models
import Testing

@testable import ReviewUI

/// Which line is compared against which. The comparison itself is `IntralineDiffTests`; this is the
/// pairing — the hunk's own change runs cut into blocks, and what happens to a line the block has
/// no counterpart for.
@Suite("Diff emphasis")
struct DiffEmphasisTests {
    @Test("A removal and the addition below it are compared with each other", .tags(.intralineDiff))
    func aPairIsCompared() {
        let ranges = DiffEmphasis.ranges(of: hunk([
            .context(0, old: 1, new: 1, "before"),
            .removal(1, old: 2, "let x = 1"),
            .addition(2, new: 2, "let x = 2"),
            .context(3, old: 3, new: 3, "after")
        ]))

        #expect(ranges[1] == [8..<9])
        #expect(ranges[2] == [8..<9])
        // A context line is never a side of anything.
        #expect(ranges[0] == nil)
        #expect(ranges[3] == nil)
    }

    /// The unequal-count rule. Three removals against one addition pair the first of each by
    /// position; the two with nothing to be compared against keep their end-to-end tint and no mark
    /// at all — a mark would have to claim a counterpart that does not exist.
    @Test("A run whose sides do not pair one to one leaves the surplus unmarked", .tags(.intralineDiff))
    func theSurplusSideIsLeftAlone() {
        let ranges = DiffEmphasis.ranges(of: hunk([
            .removal(0, old: 1, "let a = 1"),
            .removal(1, old: 2, "let b = 2"),
            .removal(2, old: 3, "let c = 3"),
            .addition(3, new: 1, "let a = 9")
        ]))

        #expect(ranges[0] == [8..<9])
        #expect(ranges[3] == [8..<9])
        #expect(ranges[1] == nil)
        #expect(ranges[2] == nil)
    }

    /// Reported from a real review: a block moved one level deeper and nothing else, and every
    /// line lit its whole lead on both sides instead of the four spaces that actually came.
    @Test("A re-indented block marks only each line's new spaces", .tags(.intralineDiff))
    func aReindentedBlockMarksOnlyTheDelta() {
        let ranges = DiffEmphasis.ranges(of: hunk([
            .removal(0, old: 1, "    if enabled {"),
            .removal(1, old: 2, "        act()"),
            .removal(2, old: 3, "    }"),
            .addition(3, new: 1, "        if enabled {"),
            .addition(4, new: 2, "            act()"),
            .addition(5, new: 3, "        }")
        ]))

        #expect(ranges[0] == nil)
        #expect(ranges[1] == nil)
        #expect(ranges[2] == nil)
        // The marked spaces sit right after the shared lead — whitespace being
        // indistinguishable, that is where the arrival reads from.
        #expect(ranges[3] == [4..<8])
        #expect(ranges[4] == [8..<12])
        #expect(ranges[5] == [4..<8])
    }

    /// The shape a freshly wrapped block has: a branch line and its brace arrive, and the block
    /// between them only moves one level deeper. Paired by position the block stands off by one
    /// against itself, and marks land on lines that merely share a word (reported from a real
    /// review).
    @Test("A block wrapped in a new branch pairs against itself, not by position", .tags(.intralineDiff))
    func aWrappedBlockPairsAgainstItself() {
        let ranges = DiffEmphasis.ranges(of: hunk([
            .removal(0, old: 1, "    save()"),
            .removal(1, old: 2, "    log(result)"),
            .addition(2, new: 1, "    if enabled {"),
            .addition(3, new: 2, "        save()"),
            .addition(4, new: 3, "        log(result)"),
            .addition(5, new: 4, "    }")
        ]))

        // The moved lines pair with themselves: only the four new spaces are marked.
        #expect(ranges[0] == nil)
        #expect(ranges[1] == nil)
        #expect(ranges[3] == [4..<8])
        #expect(ranges[4] == [4..<8])
        // The wrapper's own lines have no counterpart and keep their tint alone.
        #expect(ranges[2] == nil)
        #expect(ranges[5] == nil)
    }

    @Test("An addition with no removal at all is left alone")
    func aPureInsertionIsLeftAlone() {
        let ranges = DiffEmphasis.ranges(of: hunk([
            .context(0, old: 1, new: 1, "before"),
            .addition(1, new: 2, "let added = 1")
        ]))

        #expect(ranges.isEmpty)
    }

    /// At `-U0` two change groups abut with no context line between them to close the first, so the
    /// block has to close on the removal that opens the second one.
    @Test("A removal following an addition opens a second block rather than joining the first")
    func aSecondBlockPairsOnItsOwn() {
        let ranges = DiffEmphasis.ranges(of: hunk([
            .removal(0, old: 1, "let a = 1"),
            .addition(1, new: 1, "let a = 2"),
            .removal(2, old: 2, "let b = 3"),
            .addition(3, new: 2, "let b = 4")
        ]))

        // Paired 0↔1 and 2↔3. Paired 0↔3 the second block's numbers would be compared against the
        // first block's, and both marks would land on text that did not change.
        #expect(ranges[0] == [8..<9])
        #expect(ranges[1] == [8..<9])
        #expect(ranges[2] == [8..<9])
        #expect(ranges[3] == [8..<9])
    }

    /// Two changes in one hunk, cut apart by unchanged lines: the pairing follows the change runs,
    /// so the second run's removal is never compared against the first run's addition.
    @Test("Context between two changes keeps their lines out of each other's comparison")
    func runsDoNotBleedIntoEachOther() {
        let ranges = DiffEmphasis.ranges(of: hunk([
            .removal(0, old: 1, "let a = 1"),
            .addition(1, new: 1, "let a = 2"),
            .context(2, old: 2, new: 2, "unchanged"),
            .addition(3, new: 3, "let b = 3")
        ]))

        #expect(ranges[0] == [8..<9])
        #expect(ranges[1] == [8..<9])
        #expect(ranges[3] == nil)
    }

    /// git's marker qualifies the line above it. Treated as a side it would close the block early
    /// and the pair either side of it would never be compared.
    @Test("The no-newline marker is neither a side nor a block boundary")
    func theNoNewlineMarkerIsSkipped() {
        let ranges = DiffEmphasis.ranges(of: hunk([
            .removal(0, old: 1, "let x = 1"),
            .noNewline(1),
            .addition(2, new: 1, "let x = 2")
        ]))

        #expect(ranges[0] == [8..<9])
        #expect(ranges[2] == [8..<9])
        #expect(ranges[1] == nil)
    }

    private func hunk(_ lines: [DiffLine]) -> DiffHunk {
        DiffHunk(
            id: 0,
            oldStart: 1,
            oldCount: lines.count { $0.oldNumber != nil },
            newStart: 1,
            newCount: lines.count { $0.newNumber != nil },
            heading: "",
            lines: lines
        )
    }
}
