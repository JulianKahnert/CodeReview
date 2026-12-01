import Foundation
import Testing

@testable import Models

/// The half of a mark that has no git in it (ADR-009): where a worktree-side region sits in the
/// index, and what the new index blob is byte for byte. Both are pure, so the awkward cases —
/// a hunk straddling the region, lines only the index holds, a file that does not end in a
/// newline — are covered here rather than by building a repository for each.
@Suite("Index splice")
struct IndexSpliceTests {
    // MARK: - Lines and bytes

    @Test("An empty range names the gap after a line, a non-empty one starts at its first")
    func emptyRangesNameTheGapAfterALine() {
        // git's own convention: `@@ -5,3 +4,0 @@` is the gap following new-side line 4.
        #expect(IndexSplice.region(start: 5, count: 3) == 4..<7)
        #expect(IndexSplice.region(start: 4, count: 0) == 4..<4)
        #expect(IndexSplice.region(start: 1, count: 1) == 0..<1)
    }

    @Test("Lines round-trip byte for byte, terminated or not")
    func linesRoundTripByteForByte() {
        for content in ["one\ntwo\nthree\n", "one\ntwo\nthree", "\n", "one", "a\n\nb\n", ""] {
            let bytes = Data(content.utf8)
            #expect(IndexSplice.content(of: IndexSplice.lines(of: bytes)) == bytes, "\(content.debugDescription)")
        }
        // The final newline ends the last line rather than starting an empty one.
        #expect(IndexSplice.lines(of: Data("a\nb\n".utf8)).lines.count == 2)
        #expect(IndexSplice.lines(of: Data("a\nb".utf8)).lines.count == 2)
        #expect(IndexSplice.lines(of: Data("a\nb\n".utf8)).isNewlineTerminated)
        #expect(IndexSplice.lines(of: Data("a\nb".utf8)).isNewlineTerminated == false)
        #expect(IndexSplice.lines(of: Data()) == .empty)
    }

    @Test("A file this app cannot decode still round-trips")
    func undecodableBytesRoundTrip() {
        // Bytes rather than `String` throughout, so a legacy encoding cannot be corrupted by a
        // mark the way it would be by a lossy decode.
        let bytes = Data([0x61, 0x0A, 0xFF, 0xFE, 0x0A, 0x62])
        let lines = IndexSplice.lines(of: bytes)
        #expect(lines.lines.count == 3)
        #expect(lines.isNewlineTerminated == false)
        #expect(IndexSplice.content(of: lines) == bytes)
    }

    // MARK: - Where the region sits in the index

    @Test("With nothing unstaged the region maps to itself")
    func aRegionWithNoUnstagedHunksMapsToItself() {
        let mapped = IndexSplice.indexRegion(of: 10..<20, alignedBy: [])
        #expect(mapped.index == 10..<20)
        #expect(mapped.worktree == 10..<20)
    }

    @Test("An unstaged hunk before the region shifts it by the difference in length")
    func hunksBeforeTheRegionShiftIt() {
        // Two index lines where the worktree has one, entirely before the region.
        let mapped = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (1, 2), worktree: (1, 1))]
        )
        #expect(mapped.index == 11..<21)
        #expect(mapped.worktree == 10..<20)
    }

    @Test("An unstaged hunk after the region leaves it alone")
    func hunksAfterTheRegionLeaveItAlone() {
        let mapped = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (31, 5), worktree: (31, 2))]
        )
        #expect(mapped.index == 10..<20)
        #expect(mapped.worktree == 10..<20)
    }

    @Test("An unstaged hunk inside the region changes the index range's length only")
    func aHunkInsideTheRegionChangesItsLengthOnly() {
        // Wholly contained: both boundaries still map exactly, so nothing widens.
        let mapped = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (13, 1), worktree: (13, 2))]
        )
        #expect(mapped.index == 10..<19)
        #expect(mapped.worktree == 10..<20)
    }

    @Test("A hunk straddling the lower boundary widens the region onto it")
    func aHunkStraddlingTheLowerBoundaryWidens() {
        // A boundary inside an unstaged hunk has no counterpart in the index at all, so the
        // region swallows that hunk whole rather than guessing where it lands.
        let mapped = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (9, 3), worktree: (9, 4))]
        )
        #expect(mapped.index == 8..<19)
        #expect(mapped.worktree == 8..<20)
    }

    @Test("A hunk straddling the upper boundary widens the region onto it")
    func aHunkStraddlingTheUpperBoundaryWidens() {
        let mapped = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (19, 3), worktree: (19, 4))]
        )
        #expect(mapped.index == 10..<21)
        #expect(mapped.worktree == 10..<22)
    }

    @Test("A hunk that contains the whole region swallows it from both ends")
    func aHunkContainingTheWholeRegionSwallowsIt() {
        let mapped = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (6, 20), worktree: (6, 25))]
        )
        #expect(mapped.index == 5..<25)
        #expect(mapped.worktree == 5..<30)
    }

    @Test("Lines only the index holds are swallowed on either boundary, and skipped just outside it")
    func indexOnlyLinesOnTheRegionsEdgeAreSwallowed() {
        // A hunk the worktree has nothing of sits at a *position*. One exactly on the region's
        // boundary belongs to the region — which is what lets re-marking a hunk flush stale index
        // residue out.
        let atTheStart = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (11, 3), worktree: (10, 0))]
        )
        #expect(atTheStart.index == 10..<23)
        #expect(atTheStart.worktree == 10..<20)

        let atTheEnd = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (21, 2), worktree: (20, 0))]
        )
        #expect(atTheEnd.index == 10..<22)
        #expect(atTheEnd.worktree == 10..<20)

        // One line further out it is somebody else's residue, so it only shifts the region.
        let justBefore = IndexSplice.indexRegion(
            of: 10..<20,
            alignedBy: [aligned(index: (10, 2), worktree: (9, 0))]
        )
        #expect(justBefore.index == 12..<22)
        #expect(justBefore.worktree == 10..<20)
    }

    @Test("A region that is itself a position widens onto the hunk it sits in")
    func aPureDeletionRegionWidensOntoTheHunkItSitsIn() {
        // The display hunk only removes lines, so its worktree side is a gap rather than a span.
        let deletion = DiffHunk(
            id: 0,
            oldStart: 12,
            oldCount: 3,
            newStart: 12,
            newCount: 0,
            heading: "",
            lines: []
        )
        let mapped = IndexSplice.indexRegion(
            of: IndexSplice.worktreeRegion(of: deletion),
            alignedBy: [aligned(index: (11, 4), worktree: (11, 5))]
        )
        #expect(IndexSplice.worktreeRegion(of: deletion) == 12..<12)
        #expect(IndexSplice.baseRegion(of: deletion) == 11..<14)
        #expect(mapped.index == 10..<14)
        #expect(mapped.worktree == 10..<15)
    }

    // MARK: - What makes a hunk read unviewed

    @Test("Overlap touches, adjacency does not, and a position on the boundary does")
    func touchingIsWhatMakesAHunkUnviewed() {
        #expect(IndexSplice.regions(5..<10, touches: 7..<8))
        #expect(IndexSplice.regions(5..<10, touches: 3..<7))
        // Adjacent spans are separate changes: the hunk beside a viewed one stays viewed.
        #expect(IndexSplice.regions(5..<10, touches: 10..<12) == false)
        #expect(IndexSplice.regions(5..<10, touches: 3..<5) == false)
        // A position on either boundary counts, because partial credit does not exist at the hunk
        // atom — the ambiguous case has to read unviewed (ADR-009).
        #expect(IndexSplice.regions(5..<10, touches: 5..<5))
        #expect(IndexSplice.regions(5..<10, touches: 10..<10))
        #expect(IndexSplice.regions(5..<10, touches: 4..<4) == false)
        #expect(IndexSplice.regions(5..<10, touches: 11..<11) == false)
        // And a region that is itself a position reads the same way round.
        #expect(IndexSplice.regions(7..<7, touches: 5..<9))
        #expect(IndexSplice.regions(7..<7, touches: 3..<7))
        #expect(IndexSplice.regions(7..<7, touches: 3..<6) == false)
    }

    // MARK: - Index-only content no display hunk reaches

    @Test("A fragment no display hunk touches is residue whole")
    func aFragmentNoDisplayHunkTouchesIsResidueWhole() {
        let fragment = aligned(
            index: (5, 1),
            worktree: (5, 1),
            lines: [.removal(0, old: 5, "staged"), .addition(1, new: 5, "on disk")]
        )

        let residue = IndexSplice.residueLines(fragments: [fragment], against: [])

        #expect(residue.count == 1)
        #expect(residue[0].fragment.id == fragment.id)
        // The addition is worktree content the index simply has not caught up to yet — never
        // residue; only the removal is staged content with nothing to show it.
        #expect(residue[0].lines.map(\.text) == ["staged"])
    }

    @Test("A fragment whose own addition lands where the hunk's addition already sits is a stale re-stage, not a row")
    func aStaleReStageOverAnAlreadyStagedPositionContributesNothing() {
        // The run's own addition is "after" at worktree line 5; a further, not-yet-staged edit
        // to the same position ("half staged" -> "after") is a second stage over one already
        // there — the run's own partial-stage checkbox already says so (ADR-009) — not content
        // with nowhere else to appear.
        let display = aligned(
            index: (5, 1),
            worktree: (5, 1),
            lines: [.removal(0, old: 5, "before"), .addition(1, new: 5, "after")]
        )
        let fragment = aligned(
            index: (5, 1),
            worktree: (5, 1),
            lines: [.removal(0, old: 5, "half staged"), .addition(1, new: 5, "after")]
        )

        #expect(IndexSplice.residueLines(fragments: [fragment], against: [display]).isEmpty)
    }

    @Test("An ordinary unstaged deletion is never counted twice: its own display hunk already shows it")
    func anOrdinaryUnstagedDeletionIsNeverDoubled() {
        // Same position and the same text both sides, the pitfall the display-hunk-explains
        // filter exists for: a line unchanged from `HEAD` and missing from the worktree appears
        // in both diffs.
        let display = aligned(index: (5, 1), worktree: (5, 0), lines: [.removal(0, old: 5, "line 5")])
        let fragment = aligned(index: (5, 1), worktree: (5, 0), lines: [.removal(0, old: 5, "line 5")])

        #expect(IndexSplice.residueLines(fragments: [fragment], against: [display]).isEmpty)
    }

    @Test("A fragment with no removal at all — a purely local addition — is never residue")
    func aFragmentWithNoRemovalIsNeverResidue() {
        let fragment = aligned(index: (5, 0), worktree: (5, 1), lines: [.addition(0, new: 5, "not yet staged")])

        #expect(IndexSplice.residueLines(fragments: [fragment], against: []).isEmpty)
    }

    // MARK: - The splice

    @Test("A slice is terminated unless it reaches an unterminated end")
    func aSliceIsTerminatedUnlessItReachesTheEnd() {
        let file = lines("one\ntwo\nthree")

        #expect(text(IndexSplice.slice(file, 0..<2)) == "one\ntwo\n")
        // Only a file's *last* line can be unterminated, so only a slice that reaches it is.
        #expect(text(IndexSplice.slice(file, 1..<3)) == "two\nthree")
        // A stale read must not trap: the range is clamped to what the file has.
        #expect(text(IndexSplice.slice(file, 0..<99)) == "one\ntwo\nthree")
        #expect(IndexSplice.slice(file, 2..<2).lines.isEmpty)
    }

    @Test("The splice leaves every byte outside the region exactly as it was")
    func theSpliceLeavesEveryByteOutsideTheRegion() {
        // An undecodable byte outside the region, so this asserts bytes rather than text.
        let index = IndexSplice.lines(of: Data([0x61, 0x0A, 0xFF, 0x0A, 0x62, 0x0A]))
        let spliced = IndexSplice.spliced(index, replacing: 2..<3, with: lines("Z\n"))

        #expect(IndexSplice.content(of: spliced) == Data([0x61, 0x0A, 0xFF, 0x0A, 0x5A, 0x0A]))

        // And in the middle of a longer file, where both ends have to survive.
        let longer = lines("a\nb\nc\nd\ne\nf\n")
        #expect(text(IndexSplice.spliced(longer, replacing: 1..<4, with: lines("X\nY\n"))) == "a\nX\nY\ne\nf\n")
        #expect(text(IndexSplice.spliced(longer, replacing: 0..<0, with: lines("X\n"))) == "X\na\nb\nc\nd\ne\nf\n")
    }

    @Test("Only a splice that reaches the end may change the file's final newline")
    func aSpliceAtTheEndTakesItsTerminationFromWhatItPuts() {
        // Staging a region whose worktree side has no closing newline has to leave the index
        // without one too, or the index holds a file the working tree does not have.
        #expect(text(IndexSplice.spliced(lines("a\nb\nc\n"), replacing: 2..<3, with: lines("Z"))) == "a\nb\nZ")
        #expect(text(IndexSplice.spliced(lines("a\nb\nc"), replacing: 2..<3, with: lines("Z\n"))) == "a\nb\nZ\n")
        // An interior splice cannot: the state belongs to the last line, which it did not touch.
        #expect(text(IndexSplice.spliced(lines("a\nb\nc"), replacing: 0..<1, with: lines("Z\n"))) == "Z\nb\nc")
    }

    @Test("Taking the tail away leaves the line before it terminated")
    func takingTheTailAwayLeavesTheLineBeforeItTerminated() {
        // The line that becomes the last one was terminated where it stood, so removing an
        // unterminated tail must not carry that tail's state onto it.
        #expect(text(IndexSplice.spliced(lines("a\nb\nc"), replacing: 2..<3, with: .empty)) == "a\nb\n")
        #expect(text(IndexSplice.spliced(lines("a\nb\nc\n"), replacing: 2..<3, with: .empty)) == "a\nb\n")
        // Nothing left is nothing at all, whatever the flag says.
        #expect(IndexSplice.content(of: IndexSplice.spliced(lines("a\nb"), replacing: 0..<2, with: .empty)).isEmpty)
    }

    @Test("Staging into an index that has no version of the file is the whole region")
    func stagingIntoAnEmptyIndexIsTheWholeFile() {
        // The degenerate case an added file reaches the splice with: nothing to splice into, so
        // the replacement *is* the new blob.
        #expect(text(IndexSplice.spliced(.empty, replacing: 0..<0, with: lines("new\nfile\n"))) == "new\nfile\n")
        #expect(text(IndexSplice.spliced(.empty, replacing: 0..<0, with: lines("new\nfile"))) == "new\nfile")
        #expect(IndexSplice.content(of: IndexSplice.spliced(.empty, replacing: 0..<0, with: .empty)).isEmpty)
    }

    // MARK: - Constructing a line selection (an added or deleted file's hunk)

    @Test("An additions-only hunk with an empty head returns exactly the staged lines")
    func additionsOnlyHunkWithEmptyHeadReturnsStagedLines() throws {
        // A brand-new file's only hunk: nothing on the `head` side to fall back to.
        let hunk = additionsOnly(["a", "b", "c"])

        let constructed = try #require(
            IndexSplice.constructed(of: hunk, staging: [0, 2], worktree: lines("a\nb\nc\n"), head: .empty)
        )
        #expect(text(constructed) == "a\nc\n")
    }

    @Test("A removals-only hunk with an empty worktree returns the un-staged head lines, empty once every removal is staged")
    func removalsOnlyHunkWithEmptyWorktreeReturnsUnstagedHeadLines() throws {
        // A deleted file's only hunk: nothing on the `worktree` side, so a removal not yet staged
        // is still there and one that is staged is gone.
        let hunk = removalsOnly(["a", "b", "c"])
        let head = lines("a\nb\nc\n")

        let none = try #require(IndexSplice.constructed(of: hunk, staging: [], worktree: .empty, head: head))
        #expect(text(none) == "a\nb\nc\n")

        let all = try #require(IndexSplice.constructed(of: hunk, staging: [0, 1, 2], worktree: .empty, head: head))
        #expect(all == .empty)
    }
}

// MARK: - Fixture

/// An alignment hunk named by the ranges the arithmetic reads. The splice never looks at the
/// text, which is exactly why it can be tested without one.
private func aligned(
    index: (start: Int, count: Int),
    worktree: (start: Int, count: Int),
    lines: [DiffLine] = []
) -> DiffHunk {
    DiffHunk(
        id: 0,
        oldStart: index.start,
        oldCount: index.count,
        newStart: worktree.start,
        newCount: worktree.count,
        heading: "",
        lines: lines
    )
}

private func lines(_ content: String) -> IndexSplice.Lines {
    IndexSplice.lines(of: Data(content.utf8))
}

/// A whole-file addition's one hunk: every line a `+`, nothing on the old side.
private func additionsOnly(_ texts: [String]) -> DiffHunk {
    DiffHunk(
        id: 0,
        oldStart: 0,
        oldCount: 0,
        newStart: 1,
        newCount: texts.count,
        heading: "",
        lines: texts.enumerated().map { offset, text in
            DiffLine(id: offset, kind: .addition, oldNumber: nil, newNumber: offset + 1, text: text)
        }
    )
}

/// A whole-file deletion's one hunk: every line a `-`, nothing on the new side.
private func removalsOnly(_ texts: [String]) -> DiffHunk {
    DiffHunk(
        id: 0,
        oldStart: 1,
        oldCount: texts.count,
        newStart: 1,
        newCount: 0,
        heading: "",
        lines: texts.enumerated().map { offset, text in
            DiffLine(id: offset, kind: .removal, oldNumber: offset + 1, newNumber: nil, text: text)
        }
    )
}

private func text(_ lines: IndexSplice.Lines) -> String {
    // swiftlint:disable:next optional_data_string_conversion
    String(decoding: IndexSplice.content(of: lines), as: UTF8.self)
}
