import ComposableArchitecture
import Foundation
import Models
import Testing

@testable import ReviewUI

/// The line layer (ADR-009): descend into the highlighted hunk, a cursor over its change lines,
/// and `Space` toggling the line under it — staged out, unstaged in.
/// Ported from `ReviewFeatureTests` at the `DiffFeature`/`LineModeFeature` seam.
@Suite("Line layer", .tags(.lineStaging))
@MainActor
struct LineModeFeatureTests {
    /// One hunk, two runs; change-line ids 2/3 (line 3's pair) and 6/7 (line 6's pair).
    private func twoRunFile(_ path: String = "a.txt") -> ChangedFile {
        ChangedFile(path: path, change: .modified, diff: .text([
            hunk(id: 0, covering: 1...9, changing: [3, 6])
        ]))
    }

    private func reviewing(_ file: ChangedFile) -> ReviewFeature.State {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        return state
    }

    // MARK: - In and out

    @Test("Descend opens the hunk's lines with the cursor on the first change")
    func descendOpensTheLines() {
        var state = reviewing(twoRunFile())

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode?.cursor == 2)
    }

    @Test("Descending from a sub-hunk starts the cursor on that run's first change")
    func descendFromASubHunkStartsOnItsRun() {
        var file = twoRunFile()
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = reviewing(file)
        state.diff.highlight(DiffFeature.HunkLocation(hunk: 0, run: 1))

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode?.cursor == 6)
    }

    @Test("Descend with a top visible row seeds the cursor there, not at the hunk's first change")
    func descendSeedsFromTheTopVisibleRow() {
        var state = reviewing(twoRunFile())
        // Line 4, a context row between the two runs: the next stop past it is run 1's removal.
        state.diff.topVisibleRowID = rowID("h0l4")

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode?.cursor == 6)
    }

    @Test("A top row from another hunk or file falls back to the hunk's first change")
    func descendFallsBackWhenTheTopRowIsElsewhere() {
        var state = reviewing(twoRunFile())
        state.diff.topVisibleRowID = rowID("h9l0")

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode?.cursor == 2)
    }

    @Test("A top row on the hunk's own banner seeds the hunk's first change")
    func descendSeedsFromTheBanner() {
        var state = reviewing(twoRunFile())
        state.diff.topVisibleRowID = rowID("h0")

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode?.cursor == 2)
    }

    @Test("A top row scrolled past the hunk's last change seeds that last change")
    func descendSeedsTheLastChangeWhenScrolledPastIt() {
        var state = reviewing(twoRunFile())
        // Line 10, the last context row — after every change in the hunk.
        state.diff.topVisibleRowID = rowID("h0l10")

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode?.cursor == 7)
    }

    @Test("A top row on a run's own separator seeds that run's first change")
    func descendSeedsFromASeparator() {
        var file = twoRunFile()
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = reviewing(file)
        state.diff.highlight(DiffFeature.HunkLocation(hunk: 0, run: 1))
        state.diff.topVisibleRowID = rowID("h0r1")

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode?.cursor == 6)
    }

    @Test("A top row outside the highlighted run clamps to that run, never a sibling's")
    func descendClampsToTheHighlightedRunEvenWhenTheTopRowIsElsewhere() {
        var file = twoRunFile()
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = reviewing(file)
        state.diff.highlight(DiffFeature.HunkLocation(hunk: 0, run: 1))
        // Line 0 sits inside run 0 — outside the highlighted run 1 entirely.
        state.diff.topVisibleRowID = rowID("h0l0")

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode?.cursor == 6)
    }

    @Test("Descend opens a folded hunk's lines directly")
    func descendOpensAFoldedHunk() {
        // A viewed hunk folds to its banner; the layer renders every line regardless, so
        // the second read lives here as much as in the look-again.
        var file = twoRunFile()
        file.setViewed(true)
        var state = reviewing(file)
        #expect(state.diff.collapsedHunkIDs.contains(0))

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode != nil)
        #expect(state.diff.hunkContents.rowIDs.count == 1 + file.hunks[0].lines.count)
    }

    @Test("Ascend closes the layer and the highlight still stands")
    func ascendClosesTheLayer() {
        var state = reviewing(twoRunFile())
        let highlighted = state.diff.highlightedLocation
        state.diff.enterLineLayer()

        // The parent's ascend handling: nil the layer, return focus to the diff.
        state.diff.lineMode = nil
        state.setFocus(.diff)

        #expect(state.focus == .diff)
        #expect(state.diff.lineMode == nil)
        #expect(state.diff.highlightedLocation == highlighted)
    }

    @Test("A hunkless file has no lines to open")
    func aHunklessFileHasNoLines() {
        var state = reviewing(binary("icon.png"))

        state.diff.enterLineLayer()

        #expect(state.diff.lineMode == nil)
    }

    // MARK: - Cursor and keys

    @Test("The cursor walks change lines only, clamped at the ends")
    func theCursorWalksChangeLines() {
        var state = reviewing(twoRunFile())
        state.diff.enterLineLayer()

        state.diff.lineMode?.moveCursor(by: 1)
        #expect(state.diff.lineMode?.cursor == 3)
        // Straight over the context gap: the next stop is run 1's removal.
        state.diff.lineMode?.moveCursor(by: 1)
        #expect(state.diff.lineMode?.cursor == 6)
        state.diff.lineMode?.moveCursor(by: 2)
        #expect(state.diff.lineMode?.cursor == 7)
        state.diff.lineMode?.moveCursor(by: 1)
        #expect(state.diff.lineMode?.cursor == 7)
    }

    // MARK: - Where the editor's caret goes (ADR-003)

    @Test("A removal under the cursor answers at the cursor, not at the hunk's first change", .tags(.openInEditor))
    func aRemovalAnswersWhereTheCursorIs() {
        var state = reviewing(twoRunFile())
        state.diff.enterLineLayer()
        state.diff.lineMode?.moveCursor(by: 2)

        // Cursor on run 1's removal (id 6). Its content was taken out after new-side line 5.
        #expect(state.diff.lineMode?.cursor == 6)
        #expect(state.diff.editorLine == 6)
        #expect(state.diff.editorLine != state.diff.selectedHunks[0].anchorLine)
    }

    @Test("An addition under the cursor answers with its own number", .tags(.openInEditor))
    func anAdditionAnswersWithItsNewNumber() {
        var state = reviewing(twoRunFile())
        state.diff.enterLineLayer()
        state.diff.lineMode?.moveCursor(by: 3)

        #expect(state.diff.lineMode?.cursor == 7)
        #expect(state.diff.editorLine == 6)
    }

    @Test("Out of line-mode the caret follows the highlighted run", .tags(.openInEditor))
    func theHighlightedRunIsWhatAnswers() {
        var file = twoRunFile()
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = reviewing(file)
        state.diff.highlight(DiffFeature.HunkLocation(hunk: 0, run: 1))

        // The second sub-hunk is highlighted, so the first one's anchor is the wrong answer.
        #expect(state.diff.editorLine == state.diff.selectedHunks[0].changeRuns[1].anchorLine)
        #expect(state.diff.editorLine != state.diff.selectedHunks[0].anchorLine)
    }

    @Test("The layer keeps its keys and silences the hunk-level ones")
    func theLayerGatesItsKeys() {
        var state = reviewing(twoRunFile())
        state.diff.enterLineLayer()
        state.setFocus(.lines)

        #expect(state.dispatch(for: KeyInput(.j)) == .motion(.next))
        #expect(state.dispatch(for: KeyInput(.space)) == .markToggled)
        #expect(state.dispatch(for: KeyInput(.escape)) == .motion(.ascend))
        // The two that open a session read the cursor as the line to open at (ADR-010);
        // `Enter` folds a hunk, which is the ring the layer is inside of.
        #expect(state.dispatch(for: KeyInput(.i)) == .editStarted)
        #expect(state.dispatch(for: KeyInput(.t)) == .todoStarted)
        #expect(state.dispatch(for: KeyInput(.return)) == nil)
    }

    // MARK: - Insert and the review marker, from the layer (ADR-010)

    @Test("i opens the session over the whole hunk, at the line under the cursor", .tags(.lineAnchoredEdit))
    func insertOpensAtTheCursorLine() async throws {
        let fixture = twoRunFile()
        var state = reviewing(fixture)
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        // The second run's removal — deliberately not the hunk's first change, which is
        // where hunk-mode's `i` would have opened.
        state.diff.lineMode?.moveCursor(by: 2)
        try #require(state.diff.lineMode?.cursor == 6)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.finish()
        await store.skipReceivedActions()

        let session = try #require(store.state.diff.editor.session)
        // The buffer is the whole hunk's new side either way — the cursor is the only thing
        // the line under it moves.
        #expect(session.originalLines.count == 9)
        #expect(session.lines == 1..<10)
        #expect(session.cursorLine == 5)
        #expect(store.state.focus == .insert)
    }

    @Test("Leaving the session returns to the layer it was opened from", .tags(.lineAnchoredEdit))
    func leavingReturnsToTheLayer() async {
        let fixture = twoRunFile()
        var state = reviewing(fixture)
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        state.diff.lineMode?.moveCursor(by: 2)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.finish()
        await store.skipReceivedActions()
        // Nothing typed, so nothing is written — `Esc` still has to unwind exactly one ring.
        await store.press(.escape)
        await store.finish()
        await store.skipReceivedActions()

        #expect(store.state.focus == .lines)
        #expect(store.state.diff.lineMode?.cursor == 6)
    }

    @Test("A hunk-mode session still opens at the hunk's first change", .tags(.lineAnchoredEdit))
    func hunkModeIsUnchanged() async throws {
        let fixture = twoRunFile()
        let state = reviewing(fixture)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.finish()
        await store.skipReceivedActions()

        #expect(store.state.diff.editor.session?.cursorLine == 2)
        await store.press(.escape)
        await store.finish()
        await store.skipReceivedActions()
        #expect(store.state.focus == .diff)
    }

    @Test("t seeds the marker above the line under the cursor, indented like it", .tags(.reviewTodo))
    func todoSeedsTheMarkerAtTheCursorLine() async throws {
        let fixture = hunked("a.swift", lines: [
            .context(0, old: 1, new: 1, "func demo() {"),
            .addition(1, new: 2, "    let first = 1"),
            .addition(2, new: 3, "        let second = 2"),
            .context(3, old: 2, new: 4, "}")
        ])
        var state = reviewing(fixture)
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        state.diff.lineMode?.moveCursor(by: 1)
        try #require(state.diff.lineMode?.cursor == 2)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.finish()
        await store.skipReceivedActions()

        let session = try #require(store.state.diff.editor.session)
        // Above the *cursor's* line, and wearing that line's indentation rather than the
        // hunk's first change's.
        #expect(session.markerLine == "        // TODO(review): ")
        #expect(session.markerLineIndex == 2)
        #expect(session.buffer == [
            "func demo() {",
            "    let first = 1",
            "        // TODO(review): ",
            "        let second = 2",
            "}"
        ].joined(separator: "\n"))
    }

    @Test("A removal under the cursor opens where its content was taken out", .tags(.lineAnchoredEdit))
    func aRemovalOpensAtItsBoundary() async throws {
        let fixture = twoRunFile()
        var state = reviewing(fixture)
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        state.diff.lineMode?.moveCursor(by: 2)
        try #require(state.diff.selectedFile?.hunks[0].lines[6].kind == .removal)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.finish()
        await store.skipReceivedActions()

        // The removed line is not in the new-side slice, so the marker goes at the slot its
        // content came out of — `deletionBoundary`'s rule, per line.
        #expect(store.state.diff.editor.session?.markerLineIndex == 5)
    }

    @Test(
        "A session opened from the layer aims the pane at the hunk it opened over, not at a hidden line row",
        .tags(.lineAnchoredEdit)
    )
    func theRevealedRowIsOnScreen() throws {
        var state = reviewing(twoRunFile())
        state.diff.enterLineLayer()
        let content = try stitchedContent(of: "a.txt", in: [twoRunFile()])
        state.diff.editor.enterInsert(todo: false, hunkID: 0, at: state.diff.lineMode?.cursor, content: content)

        // The hunk stays rendered behind the card, so its own banner is what has to stay on
        // screen — and only as far as showing it needs, since it may already be visible.
        let reveal = try #require(state.diff.diffReveal)
        #expect(reveal == DiffReveal(rowID: rowID("h0"), placement: .nearestEdge))
        #expect(state.diff.hunkContents.contains { $0.id == reveal.rowID })
    }

    // MARK: - The mark

    @Test("Space means the line under the cursor")
    func spaceMeansTheCursorLine() throws {
        let file = twoRunFile()
        var state = reviewing(file)
        state.diff.enterLineLayer()
        state.setFocus(.lines)

        let intent = try #require(state.markIntent())
        #expect(intent.target == .lines(file, file.hunks[0], [2]))
        #expect(intent.viewed)
    }

    @Test("A staged line's Space unstages it — the toggle, per line")
    func aStagedLineToggles() throws {
        var file = twoRunFile()
        file.setViewed(true, ofLines: [2], inHunk: 0)
        var state = reviewing(file)
        state.diff.enterLineLayer()
        state.setFocus(.lines)

        let clearing = try #require(state.markIntent())
        #expect(clearing.target == .lines(file, file.hunks[0], [2]))
        #expect(clearing.viewed == false)
    }

    @Test("The landed mark dims the line, and the cursor stays put")
    func theLandedMarkDimsTheLine() {
        let file = twoRunFile()
        var state = reviewing(file)
        state.diff.enterLineLayer()
        state.setFocus(.lines)

        state.applyMark(.lines(file, file.hunks[0], [2]), viewed: true)

        #expect(state.diff.selectedFile?.hunks[0].viewedLines == [2])
        #expect(state.diff.lineMode?.cursor == 2)
    }

    @Test("A mid-run mark pins nothing; a run-completing one pins the seam")
    func onlyAVisibleSeamPins() {
        let file = twoRunFile()
        var state = reviewing(file)
        state.diff.enterLineLayer()
        state.setFocus(.lines)

        // Half of run 0: no run completes, the derivation shows no seam — pinning here
        // would resurrect the split presentation the retired key produced.
        state.applyMark(.lines(file, file.hunks[0], [2]), viewed: true)
        state.diff.lineMode = nil
        state.setFocus(.diff)
        #expect(state.diff.atomOrder == [DiffFeature.HunkLocation(hunk: 0)])

        // The rest of run 0: the seam is visible now and must survive later uniforming.
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        state.applyMark(.lines(file, file.hunks[0], [3]), viewed: true)
        state.diff.lineMode = nil
        state.setFocus(.diff)
        #expect(state.diff.atomOrder.count == 2)
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        state.applyMark(.lines(file, file.hunks[0], [6, 7]), viewed: true)
        #expect(state.diff.atomOrder.count == 2)
    }

    // MARK: - Lifetimes

    @Test("A redelivery clamps the cursor; a vanished hunk closes the layer")
    func aRedeliveryClampsTheSession() {
        var state = reviewing(twoRunFile())
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        state.diff.lineMode?.moveCursor(by: 2)

        state.apply(ChangeSet(files: [twoRunFile()]))
        #expect(state.focus == .lines)
        #expect(state.diff.lineMode?.cursor == 6)

        state.apply(ChangeSet(files: [binary("a.txt")]))
        #expect(state.focus == .diff)
        #expect(state.diff.lineMode == nil)
    }

    @Test("Leaving the file leaves the layer")
    func leavingTheFileLeavesTheLayer() {
        var state = reviewing(twoRunFile())
        state.apply(ChangeSet(files: [twoRunFile(), twoRunFile("b.txt")]))
        state.diff.enterLineLayer()
        state.setFocus(.lines)

        state.selectFile("b.txt")

        #expect(state.focus == .diff)
        #expect(state.diff.lineMode == nil)
    }

    @Test("A click on the file already selected still closes the layer")
    func aSameFileClickClosesTheLayer() {
        var state = reviewing(twoRunFile())
        state.diff.enterLineLayer()
        state.setFocus(.lines)

        // What the file-tree's click does for the row already selected: focus moves first,
        // and `selectFile` must not strand the session behind its same-file early return.
        state.setFocus(.fileList)
        state.selectFile("a.txt")

        #expect(state.diff.lineMode == nil)
    }

    // MARK: - What the pane renders

    @Test("The layer renders the whole hunk: cursor active, staged dimmed")
    func theLayerResolvesItsRows() {
        var file = twoRunFile()
        file.setViewed(true, ofLines: [6, 7], inHunk: 0)
        var state = reviewing(file)
        state.diff.enterLineLayer()

        let rows = state.diff.hunkContents
        // Header plus every line — the run partition waits one ring further out.
        #expect(rows.rowIDs.count == 1 + file.hunks[0].lines.count)
        #expect(rows.first?.selection == SelectionState.unselected)

        let lines = rows.allLines
        #expect(lines.first { $0.line.id == 2 }?.selection == .active)
        #expect(lines.first { $0.line.id == 6 }?.isViewed == true)
        #expect(lines.first { $0.line.id == 3 }?.isViewed == false)
        // The cursor row, and the pane may move only as far as showing it needs (ADR-003).
        #expect(state.diff.diffReveal == DiffReveal(rowID: rowID("h0l2"), placement: .nearestEdge))
    }

    // MARK: - What the ring outside sees (ADR-009)

    @Test("A line staged in the layer leaves the hunk in progress in hunk-mode")
    func aStagedLineShowsInHunkMode() throws {
        var file = twoRunFile()
        // One line of a two-line run: the run stays unviewed, so nothing splits and the hunk is
        // still one atom — the case that used to look untouched from out here.
        file.setViewed(true, ofLines: [2], inHunk: 0)
        let state = reviewing(file)

        let part = try #require(state.diff.hunkContents.first)
        #expect(part.mark == .partiallyViewed)
        #expect(part.isFolded == false)
        // And *where* it stands: the staged line steps back, its unstaged pair does not.
        let lines = state.diff.hunkContents.allLines
        #expect(lines.first { $0.line.id == 2 }?.isViewed == true)
        #expect(lines.first { $0.line.id == 3 }?.isViewed == false)
        // One staged line is progress on the file as well, so the tree stops reading untouched.
        #expect(state.fileTree.partiallyViewedFileIDs.contains(file.id))
    }

    @Test("A line staged inside a sub-hunk leaves that seam in progress, not its sibling")
    func aStagedLineShowsOnItsOwnSubHunk() throws {
        var file = twoRunFile()
        file.setViewed(true, ofRun: 0, inHunk: 0)
        file.setViewed(true, ofLines: [6], inHunk: 0)
        let state = reviewing(file)

        // Run 0 is whole, run 1 holds one of its two lines: the family renders split, and each
        // opening row claims its own atom's state (ADR-009's per-atom rule).
        #expect(state.diff.hunkContents.first?.mark == .viewed)
        let seam = try #require(state.diff.hunkContents.first { $0.run == 1 })
        #expect(seam.mark == .partiallyViewed)
    }

    @Test("Residue reads as progress rather than as untouched")
    func residueReadsAsProgress() throws {
        var file = twoRunFile()
        guard case .text(var hunks) = file.diff else { return }
        // The seam's veto: the index holds content of this hunk that no run claims. It keeps the
        // family whole so `Space` can flush it — and it is still progress, not nothing (Q4/101).
        hunks[0].hasIndexResidue = true
        file = ChangedFile(path: file.path, change: file.change, diff: .text(hunks))
        let state = reviewing(file)

        #expect(state.diff.hunkContents.first?.mark == .partiallyViewed)
        #expect(state.fileTree.partiallyViewedFileIDs.contains(file.id))
    }

    // MARK: - LineModeFeature on its own store

    private func lineMode(
        cursor: DiffLine.ID,
        in file: ChangedFile,
        hunkID: DiffHunk.ID = 0
    ) -> LineModeFeature.State {
        LineModeFeature.State(
            files: [file],
            selectedFileID: file.id,
            hunkID: hunkID,
            cursor: cursor
        )
    }

    @Test("The isolated reducer steps the cursor the same way, clamped at the ends")
    func isolatedCursorMotion() async {
        let state = lineMode(cursor: 2, in: twoRunFile())
        let store = TestStore(initialState: state) { LineModeFeature() }

        await store.send(.nextLineRequested) { $0.moveCursor(by: 1) }
        #expect(store.state.cursor == 3)
        await store.send(.previousLineRequested) { $0.moveCursor(by: -1) }
        #expect(store.state.cursor == 2)
    }

    @Test("revalidate() clamps to the first surviving change line, or reports the hunk is gone")
    func isolatedRevalidate() {
        var state = lineMode(cursor: 6, in: twoRunFile())

        // The hunk survives but no longer holds line 6 — the second run resolved, leaving only
        // the first — so the cursor clamps to its first surviving change line.
        let reshaped = ChangedFile(
            path: "a.txt",
            change: .modified,
            diff: .text([hunk(id: 0, covering: 1...9, changing: [3])])
        )
        state.setFiles([reshaped])
        let survivedTheReshape = state.revalidate()
        #expect(survivedTheReshape)
        #expect(state.cursor == 2)

        // The hunk itself is gone.
        state.setFiles([binary("a.txt")])
        let survivedRemoval = state.revalidate()
        #expect(survivedRemoval == false)
    }
}
