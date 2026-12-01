import Models
import Testing

@testable import ReviewUI

/// The per-line verdict behind *Stage line by line*: which of a hunk's change lines the index already
/// holds, read off the same `-U0` alignment the region arithmetic uses. Additions match by
/// worktree line number, removals by content in order — the two cases with the two failure
/// shapes, covered pure.
@Suite("Viewed lines", .tags(.lineStaging))
struct ViewedLinesTests {
    /// `hunk(covering: 1...9, changing: [3, 6])`: change-line ids are 2/3 (line 3's pair)
    /// and 6/7 (line 6's pair).
    private var display: DiffHunk {
        hunk(id: 0, covering: 1...9, changing: [3, 6])
    }

    @Test("A clean region reads every change line as staged")
    func aCleanRegionIsAllViewed() {
        #expect(IndexSplice.viewedLineIDs(of: display, alignedBy: []) == [2, 3, 6, 7])
    }

    @Test("An unstaged change unmarks its addition by number and its removal by content")
    func anUnstagedChangeUnmarksItsPair() {
        let fragment = DiffHunk(
            id: 0,
            oldStart: 6,
            oldCount: 1,
            newStart: 6,
            newCount: 1,
            heading: "",
            lines: [
                .removal(0, old: 6, "line 6"),
                .addition(1, new: 6, "line 6 changed")
            ]
        )
        #expect(IndexSplice.viewedLineIDs(of: display, alignedBy: [fragment]) == [2, 3])
    }

    @Test("A mid-run partial reads line by line: the removal staged, the addition not")
    func aMidRunPartialReadsLineByLine() {
        // The index holds HALF 3: "line 3" is already gone (staged), "line 3 changed" is
        // not yet there (unstaged) — exactly what `git add -p`'s `e` leaves behind.
        let fragment = DiffHunk(
            id: 0,
            oldStart: 3,
            oldCount: 1,
            newStart: 3,
            newCount: 1,
            heading: "",
            lines: [
                .removal(0, old: 3, "HALF 3"),
                .addition(1, new: 3, "line 3 changed")
            ]
        )
        #expect(IndexSplice.viewedLineIDs(of: display, alignedBy: [fragment]) == [2, 6, 7])
    }

    @Test("Residue the display does not show unmarks nothing")
    func residueUnmarksNothing() {
        // Index-only content in a context gap: its fragment matches no display line, so the
        // line verdicts stay true — the run-level veto is what handles the gap (ADR-009).
        let fragment = DiffHunk(
            id: 0,
            oldStart: 5,
            oldCount: 1,
            newStart: 5,
            newCount: 1,
            heading: "",
            lines: [
                .removal(0, old: 5, "RESIDUE"),
                .addition(1, new: 5, "line 5")
            ]
        )
        #expect(IndexSplice.viewedLineIDs(of: display, alignedBy: [fragment]) == [2, 3, 6, 7])
    }

    @Test("Gap residue cannot claim a same-text removal in a run")
    func gapResidueCannotClaimASameTextRemoval() {
        // The staged removal of "line 3" and gap residue whose fragment also removes
        // "line 3": only fragments touching a *run* may offer removal texts, so the twin in
        // the gap matches nothing and the genuinely staged removal keeps its verdict.
        let fragment = DiffHunk(
            id: 0,
            oldStart: 5,
            oldCount: 1,
            newStart: 5,
            newCount: 1,
            heading: "",
            lines: [
                .removal(0, old: 5, "line 3"),
                .addition(1, new: 5, "line 5")
            ]
        )
        #expect(IndexSplice.viewedLineIDs(of: display, alignedBy: [fragment]) == [2, 3, 6, 7])
    }

    @Test("Identical removed lines match in order, one verdict each")
    func identicalRemovalsMatchInOrder() {
        let twins = DiffHunk(
            id: 0,
            oldStart: 1,
            oldCount: 3,
            newStart: 1,
            newCount: 1,
            heading: "",
            lines: [
                .removal(0, old: 1, "dup"),
                .removal(1, old: 2, "dup"),
                .context(2, old: 3, new: 1, "keep")
            ]
        )
        // One of the two is still in the index: exactly one display removal reads unstaged.
        let fragment = DiffHunk(
            id: 0,
            oldStart: 1,
            oldCount: 1,
            newStart: 0,
            newCount: 0,
            heading: "",
            lines: [.removal(0, old: 1, "dup")]
        )
        let viewed = IndexSplice.viewedLineIDs(of: twins, alignedBy: [fragment])
        #expect(viewed.count == 1)
        // Two identical lines can at worst swap verdicts — the same bytes either way.
        #expect(viewed.isSubset(of: [0, 1]))
    }

    @Test("The optimistic line mark keeps all three verdicts coherent")
    func theOptimisticLineMarkStaysCoherent() {
        var file = ChangedFile(path: "a.txt", change: .modified, diff: .text([display]))
        try? #require(file.hunks[0].changeRuns.count == 2)

        // Half of run 0: lines stamped, run still unviewed (mid-run rule).
        file.setViewed(true, ofLines: [2], inHunk: 0)
        #expect(file.hunks[0].viewedLines == [2])
        #expect(file.hunks[0].viewedRuns == [false, false])

        // The rest of run 0: the run completes from its lines.
        file.setViewed(true, ofLines: [3], inHunk: 0)
        #expect(file.hunks[0].viewedRuns == [true, false])
        #expect(file.hunks[0].isViewed == false)

        // All of run 1 in one set: hunk and file complete.
        file.setViewed(true, ofLines: [6, 7], inHunk: 0)
        #expect(file.hunks[0].isViewed)
        #expect(file.isViewed)

        // A stale id drops the whole apply, never a partial flip.
        let before = file
        file.setViewed(false, ofLines: [2, 99], inHunk: 0)
        #expect(file == before)
    }
}
