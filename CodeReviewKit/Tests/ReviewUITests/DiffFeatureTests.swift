import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// The diff pane: the highlighted atom, hunk motion and roll-over, folds, and the split
/// presentation. Absorbs `ReviewSplitTests.swift` whole.
@Suite("Diff feature")
@MainActor
struct DiffFeatureTests {
    /// This suite builds its states directly rather than through `reviewing(_:)`, so the switch
    /// is written off here instead — `MarkAdvanceTests` is the suite that tests it, and a mark
    /// spending an unexpected step of motion would misread as a bug in every test below.
    init() {
        resetMovesOnAfterMarking()
    }

    // MARK: - Hunk highlight and hunk motion

    @Test("j and k step the highlight through the file's hunks")
    func walksHunks() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(2) }
        await store.press(.k)
        await store.receive(\.diff.previousAtomRequested) { $0.diff.highlight(1) }
    }

    @Test("The highlight never wraps within a file")
    func hunkMotionDoesNotWrap() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.k)
        await store.receive(\.diff.previousAtomRequested)
        await store.receive(\.diff.delegate.rollOverRequested)
        #expect(store.state.diff.highlightedHunkID == 0)

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested)
        await store.receive(\.diff.delegate.rollOverRequested)
        #expect(store.state.diff.highlightedHunkID == 1)
        #expect(store.state.selectedFileID == "a.txt")
    }

    @Test("Changing the file selection resets the highlight to the new file's first hunk")
    func selectionResetsTheHighlight() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3), changed("b.txt", hunks: 3)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.press(.escape) { $0.setFocus(.fileList) }
        await store.press(.j) { $0.selectFile("b.txt") }

        #expect(store.state.diff.highlightedHunkID == 0)
    }

    @Test("A file motion that has nowhere to go leaves the highlight where it is")
    func aBlockedFileMotionKeepsTheHighlight() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("only.txt", hunks: 3)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.press(.escape) { $0.setFocus(.fileList) }

        // The only file is already selected, so `j` is a non-event: re-selecting it would
        // send the reviewer back to its first hunk.
        await store.press(.j)
        #expect(store.state.diff.highlightedHunkID == 1)

        // A click on the row the cursor is already on is the same non-event.
        await store.send(.fileTree(.fileSelected("only.txt")))
        await store.receive(\.fileTree.delegate.selectionRequested)
        #expect(store.state.diff.highlightedHunkID == 1)
    }

    @Test("Re-entering the same file's diff resumes on the hunk the reviewer left")
    func reEnteringKeepsTheHighlight() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.press(.escape) { $0.setFocus(.fileList) }
        await store.press(.l) { $0.setFocus(.diff) }

        // Changing the file resets the highlight; leaving the pane does not.
        #expect(store.state.diff.highlightedHunkID == 1)
    }

    @Test("A file with nothing to highlight has no highlight, and j carries on past it")
    func aFileWithoutHunksHasNoHighlight() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.addedDeletedAndBinary.changedFiles))
        let store = TestStore(initialState: state) { ReviewFeature() }

        // The binary file sorts first in the tree, and a binary diff has no hunks.
        #expect(store.state.diff.selectedFile?.diff == .binary)
        #expect(store.state.diff.highlightedHunkID == nil)

        await store.press(.l) { $0.setFocus(.diff) }

        // Nothing to step to inside the file, so the motion crosses out of it rather than
        // stranding the reviewer on a pane with no cursor (ADR-003).
        let next = try #require(store.state.fileTree.fileOrder.dropFirst().first)
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested)
        await store.receive(\.diff.delegate.rollOverRequested) { $0.selectFile(next) }
    }

    // MARK: - Flow across file boundaries (ADR-003)

    @Test("j past a file's last hunk rolls into the next file, on its first hunk", .tags(.continuousFlow))
    func rollsForwardIntoTheNextFile() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2), changed("b.txt", hunks: 3)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested)
        await store.receive(\.diff.delegate.rollOverRequested) { $0.selectFile("b.txt") }

        // The file list follows, so the two panes cannot disagree about what is being read.
        #expect(store.state.selectedFileID == "b.txt")
        #expect(store.state.diff.highlightedHunkID == 0)
    }

    @Test("k past a file's first hunk rolls back onto the previous file's last hunk")
    func rollsBackIntoThePreviousFile() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3), changed("b.txt", hunks: 2)]))
        state.selectFile("b.txt")
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        // The bottom of the previous file, not its top: `k` continues the stream backwards.
        await store.press(.k)
        await store.receive(\.diff.previousAtomRequested)
        await store.receive(\.diff.delegate.rollOverRequested) { $0.selectFile("a.txt", landingOn: .lastHunk) }
        #expect(store.state.diff.highlightedHunkID == 2)
    }

    @Test("The roll stops at both ends of the tree rather than wrapping around")
    func rollOverStopsAtTheEndsOfTheTree() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2), changed("b.txt", hunks: 2)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        store.exhaustivity = .off
        await store.press(.k)
        await store.settle()
        #expect(store.state.selectedFileID == "a.txt")
        #expect(store.state.diff.highlightedHunkID == 0)

        await store.press(.j)
        await store.settle()
        await store.press(.j)
        await store.settle()
        await store.press(.j)
        await store.settle()

        await store.press(.j)
        await store.settle()
        #expect(store.state.selectedFileID == "b.txt")
        #expect(store.state.diff.highlightedHunkID == 1)
    }

    @Test("A live update leaves the highlight on the hunk it was on")
    func highlightSurvivesAnUpdate() async {
        let before = [changed("a.txt", hunks: 3)]
        let after = [changed("a.txt", hunks: 3, text: "rewritten")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: before))
        state.diff.highlight(2)

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        #expect(store.state.diff.highlightedHunkID == 2)
    }

    @Test("A highlighted hunk that an update removes hands the highlight to the first one")
    func highlightFallsBackWhenItsHunkVanishes() async {
        let before = [changed("a.txt", hunks: 3)]
        let after = [changed("a.txt", hunks: 1)]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: before))
        state.diff.highlight(2)

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        // One hunk is highlighted at all times, so a vanished hunk cannot leave the pane
        // without a cursor.
        #expect(store.state.diff.highlightedHunkID == 0)
    }

    // MARK: - Marking a hunk

    @Test("Space marks the highlighted hunk and leaves the highlight, the selection and the focus", .tags(.hunkMark))
    func spaceMarksTheHighlightedHunk() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3), changed("b.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.diff.highlight(1)
        let store = TestStore.marking(state)

        await store.pressSpace()

        #expect(store.state.diff.viewedHunkIDs == [1])
        // Marking must not move the view: mark, look again, edit — none of which works
        // if it does, and a mark that writes the index is no exception.
        #expect(store.state.diff.highlightedHunkID == 1)
        #expect(store.state.selectedFileID == "a.txt")
        #expect(store.state.focus == .diff)
    }

    @Test("Space on a marked hunk removes the mark")
    func spaceTogglesTheHighlightedHunk() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        let store = TestStore.marking(state)

        await store.pressSpace()
        #expect(store.state.diff.viewedHunkIDs == [0])

        await store.pressSpace()
        #expect(store.state.diff.viewedHunkIDs.isEmpty)
    }

    @Test("Space with nothing to act on does nothing")
    func spaceOnACleanTreeIsANoOp() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: []))
        let store = TestStore.marking(state)

        // No selection, so there is nothing the key could mean — and nothing to ask the seam.
        await store.press(.space)
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    @Test("A refused mark does not flip, and the banner says so", .tags(.markFailure))
    func aRefusedMarkDoesNotFlip() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        let refusal = ReviewError.markRefused(path: "a.txt", reason: "it has unresolved merge conflicts.")
        let store = TestStore(initialState: state) { ReviewFeature() } withDependencies: {
            $0.reviewAdapter.setViewed = { _, _, _ in throw refusal }
        }
        store.exhaustivity = .off

        await store.send(.keyPressed(KeyInput(.space)))
        await store.finish()
        await store.skipReceivedActions()

        // The one invariant: a checkbox never claims what the index does not hold (ADR-009).
        #expect(store.state.fileTree.viewedFileCount == 0)
        #expect(store.state.diff.viewedHunkIDs.isEmpty)
        #expect(
            store.state.marking.markFailureBanner
                == MarkFailureContent(path: "a.txt", detail: "it has unresolved merge conflicts.")
        )
    }

    @Test("A mark that lands clears the banner a refused one left")
    func aLandedMarkClearsTheBanner() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.marking.markFailure = MarkFailureContent(
            path: "a.txt",
            detail: "Unable to create ‘.git/index.lock’."
        )
        let store = TestStore.marking(state)

        await store.pressSpace()

        #expect(store.state.marking.markFailureBanner == nil)
    }

    @Test("A landed mark re-reads, so what follows it was read after the write")
    func aLandedMarkRestartsTheRead() async {
        let staged = {
            var file = changed("a.txt", hunks: 2)
            file.setViewed(true, ofHunk: 0)
            return file
        }()
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        // The read a debounced watcher already had in flight when the press landed would answer
        // with the pre-mark state; restarting cancels it, so the answer comes from after the write.
        let store = TestStore.marking(state, .rereading(LockIsolated([[staged]])))

        await store.pressSpace()

        // The re-read the mark asked for already settled inside `pressSpace()`, and it agrees:
        // no checkbox moves and no fold re-opens, which is what makes "the next emission says
        // the same thing" true (ADR-009).
        #expect(store.state.diff.viewedHunkIDs == [0])
        #expect(store.state.diff.collapsedHunkIDs == [0])
    }

    @Test("A landed mark re-reads even when the file it marked has already left the diff")
    func aLandedMarkForAVanishedFileStillRestartsTheRead() async {
        let gone = changed("a.txt", hunks: 1)
        let starts = LockIsolated(0)
        var client = ReviewAdapter.quiet
        client.changes = { _, _, _ in
            starts.withValue { $0 += 1 }
            return .finished
        }
        // A live update took the file out while the mark was in flight, so nothing in the state
        // moves — but the index did change, and the read that samples it has to start after it.
        let store = TestStore.marking(ReviewFeature.State(review: .demoRepository), client)
        store.exhaustivity = .off

        await store.send(.marking(.markApplied(.hunk(gone, gone.hunks[0]), true, review: .demoRepository)))
        await store.settle()

        #expect(starts.value == 1)
    }

    // MARK: - Marking a file, and files completing themselves

    @Test("Space in the file list marks every hunk of the file, and again unmarks them all", .tags(.fileMark))
    func spaceMarksTheWholeFile() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        let store = TestStore.marking(state)

        await store.pressSpace()
        #expect(store.state.diff.viewedHunkIDs == [0, 1, 2])
        #expect(store.state.fileTree.viewedFileCount == 1)

        await store.pressSpace()
        #expect(store.state.diff.viewedHunkIDs.isEmpty)
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    @Test("Space on a partly marked file completes it, so clearing it costs a second press")
    func spaceCompletesAPartlyMarkedFile() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        state.setFocus(.diff)
        var store = TestStore.marking(state)

        await store.pressSpace()
        try #require(store.state.diff.viewedHunkIDs == [0])

        state = store.state
        state.setFocus(.fileList)
        store = TestStore.marking(state)

        // GitHub's semantic: the first press finishes the file rather than throwing
        // away the one hunk that had been judged — which one level down is also the press that
        // flushes stale residue out of the index.
        await store.pressSpace()
        #expect(store.state.diff.viewedHunkIDs == [0, 1, 2])

        await store.pressSpace()
        #expect(store.state.diff.viewedHunkIDs.isEmpty)
    }

    @Test("A file becomes complete when its last hunk is marked, and stops when any is unmarked", .tags(.fileCompletes))
    func aFileCompletesItself() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        let store = TestStore.marking(state)

        await store.pressSpace()
        try #require(store.state.fileTree.viewedFileCount == 0)

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.pressSpace()
        #expect(store.state.fileTree.viewedFileCount == 1)

        await store.press(.k)
        await store.receive(\.diff.previousAtomRequested) { $0.diff.highlight(0) }
        await store.pressSpace()
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    @Test("A file with no hunks is not complete until it is marked explicitly")
    func aHunklessFileIsNotVacuouslyComplete() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [binary("icon.png"), changed("a.txt", hunks: 1)]))
        state.selectFile("icon.png")
        let store = TestStore.marking(state)

        // Every hunk of no hunks is viewed, so a naive derivation would open the review with the
        // binary file already done and the count wrong. File-level index equality is what answers
        // instead (ADR-009, which retired the stored mark).
        #expect(store.state.diff.highlightedHunkID == nil)
        #expect(store.state.fileTree.viewedFileCount == 0)

        await store.pressSpace()
        #expect(store.state.fileTree.viewedFileIDs == ["icon.png"])

        await store.pressSpace()
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    @Test("A binary file whose bytes change comes back unviewed")
    func aBinaryFileResetsOnItsContent() async throws {
        var staged = binary("icon.png", change: .modified)
        staged.isViewed = true
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [staged]))
        let store = TestStore.marking(state, .emitting([.success([binary("icon.png", change: .modified)])]))

        try #require(store.state.fileTree.viewedFileCount == 1)

        await store.send(.onTask)
        // The staged blob stops matching the file on disk, and git says so — the stored mark's
        // documented limitation disappears entirely (ADR-009).
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: [binary("icon.png", change: .modified)])) }
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    // MARK: - A viewed file collapses itself

    @Test("Waving a file off from the file list collapses it at once")
    func theFileListToggleCollapsesImmediately() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        let store = TestStore.marking(state)

        await store.pressSpace()

        #expect(store.state.diff.isSelectedFileCollapsed)
    }

    @Test("Completing a file from inside the diff collapses it at once, its banners still navigable")
    func inDiffCompletionCollapsesAtOnce() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2), changed("b.txt", hunks: 1)]))
        state.setFocus(.diff)
        let store = TestStore.marking(state)

        await store.pressSpace()
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.pressSpace()

        // Per-hunk folding already took each hunk's lines as it was marked, so the last press just
        // folds the last hunk — there is nothing left to defer, the file reads collapsed straight
        // away.
        try #require(store.state.fileTree.viewedFileIDs == ["a.txt"])
        #expect(store.state.diff.isSelectedFileCollapsed)

        // Marking never touched the manual-expand state, so nothing but the marks changed.
        #expect(store.state.diff.collapsedHunkIDs == [0, 1])

        // The banners stay the working surface, so the reviewer can walk back into them.
        await store.press(.k)
        await store.receive(\.diff.previousAtomRequested) { $0.diff.highlight(0) }
        #expect(store.state.diff.highlightedHunkID == 0)
    }

    @Test("A file with one of several hunks marked reads as partially viewed, not viewed")
    func oneMarkedHunkIsPartial() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        let store = TestStore.marking(state)

        await store.pressSpace()
        #expect(store.state.fileTree.partiallyViewedFileIDs == ["a.txt"])
        #expect(store.state.fileTree.viewedFileIDs.isEmpty)

        // Marking the last hunk tips it over to fully viewed, and the partial flag clears.
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.pressSpace()
        #expect(store.state.fileTree.viewedFileIDs == ["a.txt"])
        #expect(store.state.fileTree.partiallyViewedFileIDs.isEmpty)
    }

    @Test("Every hunk staged with the mode bit declined reads in-progress, never complete")
    func aDeclinedModeBitKeepsTheFileInProgress() throws {
        // What the seam reports for content staged externally while the `chmod` was not: every
        // hunk is in the index, the whole *entry* is not.
        var file = changed("a.txt", hunks: 2)
        file.setViewed(true)
        file.isViewed = false
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        let store = TestStore.marking(state)

        #expect(store.state.diff.viewedHunkIDs == [0, 1])
        #expect(store.state.fileTree.viewedFileIDs.isEmpty)
        // Or the assembled commit would silently drop the `+x`.
        #expect(store.state.fileTree.partiallyViewedFileIDs == ["a.txt"])
    }

    @Test("Opening a collapsed file again does not unmark it")
    func expandingDoesNotUnmark() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        let store = TestStore.marking(state)

        await store.pressSpace()
        try #require(store.state.diff.isSelectedFileCollapsed)

        await store.press(.l) { $0.setFocus(.diff) }
        await store.press(.l)
        await store.receive(\.diff.descendRequested) { $0.diff.expandSelectedFile() }

        // Looking twice is not a change of judgment.
        #expect(store.state.diff.isSelectedFileCollapsed == false)
        #expect(store.state.fileTree.viewedFileIDs == ["a.txt"])
    }

    @Test("Space in the diff on a viewed file unmarks only the highlighted hunk, not the whole file")
    func unmarkingOneHunkLeavesTheOthers() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        let store = TestStore.marking(state)

        // Wave the whole file off from the file list, then step into its collapsed banners.
        await store.pressSpace()
        try #require(store.state.diff.isSelectedFileCollapsed)
        try #require(store.state.diff.viewedHunkIDs == [0, 1, 2])

        await store.press(.l) { $0.setFocus(.diff) }
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }

        // The reported regression: Space here used to toggle the *whole* file because it read as
        // collapsed, so one keypress cleared every hunk. It must clear only the one under the cursor
        // collapsed, so one keypress cleared every hunk. It must clear only the one under the cursor;
        await store.pressSpace()

        #expect(store.state.diff.viewedHunkIDs == [0, 2])
        #expect(store.state.fileTree.viewedFileCount == 0)
        #expect(store.state.diff.isSelectedFileCollapsed == false)
    }

    @Test("Marking a hunk folds it to its banner, leaving the others and the highlight in place", .tags(.manualFold))
    func markingAHunkCollapsesOnlyIt() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        state.setFocus(.diff)
        let store = TestStore.marking(state)

        try #require(store.state.diff.collapsedHunkIDs.isEmpty)

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.pressSpace()

        // The judged hunk folds and the two still to read stay open; Space itself moved
        // The judged hunk folds and the two still to read stay open; Space itself moved
        #expect(store.state.diff.collapsedHunkIDs == [1])
        #expect(store.state.diff.highlightedHunkID == 1)
    }

    @Test("A file re-opened to look again unfolds every hunk without losing its marks", .tags(.lookAgain))
    func lookingAgainUnfoldsTheFile() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        let store = TestStore.marking(state)

        await store.pressSpace()
        try #require(store.state.diff.collapsedHunkIDs == [0, 1])

        await store.press(.l) { $0.setFocus(.diff) }
        await store.press(.l)
        await store.receive(\.diff.descendRequested) { $0.diff.expandSelectedFile() }

        // One exception: the second read shows the lines back, the marks stay.
        #expect(store.state.diff.collapsedHunkIDs.isEmpty)
        #expect(store.state.diff.viewedHunkIDs == [0, 1])
    }

    @Test("Marking a hunk leaves a file the reviewer opened to look again expanded")
    func markingAHunkKeepsTheFileExpanded() async throws {
        let viewed = {
            var file = changed("a.txt", hunks: 2)
            file.setViewed(true)
            return file
        }()
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [viewed]))
        state.setFocus(.diff)
        state.diff.expandSelectedFile()
        let store = TestStore.marking(state)
        try #require(store.state.diff.isSelectedFileCollapsed == false)

        await store.pressSpace()
        try #require(store.state.diff.viewedHunkIDs == [1])
        #expect(store.state.diff.isSelectedFileCollapsed == false)

        // Re-marking the last hunk must not collapse the file under the reviewer: `Space` on a
        // hunk changes that hunk's mark and nothing else, and the wave-off belongs to the file
        // list's key alone.
        await store.pressSpace()
        try #require(store.state.diff.viewedHunkIDs == [0, 1])
        #expect(store.state.diff.isSelectedFileCollapsed == false)
    }

    @Test("Space on the file list drops the manual folds, so a marked file collapses whole")
    func markingAFileFromTheListDropsManualFolds() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.diff.highlight(1)
        var store = TestStore.marking(state)
        await store.pressSpace()
        try #require(store.state.diff.collapsedHunkIDs == [1])

        // `Enter` un-folds the marked hunk to read it again, without clearing its mark.
        await store.send(.keyPressed(KeyInput(.return)))
        await store.receive(\.diff.foldToggled) { $0.diff.toggleHighlightedFold() }
        try #require(store.state.diff.collapsedHunkIDs.isEmpty)

        // The wave-off from the file list collapses the file at once, so the override yields to
        // the mark exactly as it does on `Space` over a single hunk.
        state = store.state
        state.setFocus(.fileList)
        store = TestStore.marking(state)
        await store.pressSpace()

        #expect(store.state.diff.collapsedHunkIDs == [0, 1])
    }

    @Test("Looking again drops the manual folds, so no hunk is left out of the second read")
    func lookingAgainDropsManualFolds() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        var store = TestStore.marking(state)
        await store.pressSpace()
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.pressSpace()
        // Un-folded and folded again: an override that says "folded" where the mark already did.
        await store.press(.k)
        await store.receive(\.diff.previousAtomRequested) { $0.diff.highlight(0) }
        await store.send(.keyPressed(KeyInput(.return)))
        await store.receive(\.diff.foldToggled) { $0.diff.toggleHighlightedFold() }
        await store.send(.keyPressed(KeyInput(.return)))
        await store.receive(\.diff.foldToggled) { $0.diff.toggleHighlightedFold() }
        try #require(store.state.diff.collapsedHunkIDs == [0, 1])

        state = store.state
        state.diff.expandSelectedFile()
        store = TestStore(initialState: state) { ReviewFeature() }

        #expect(store.state.diff.collapsedHunkIDs.isEmpty)
    }

    @Test("j walks a viewed file's banners rather than crossing it")
    func hunkMotionWalksAViewedFilesBanners() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3), changed("b.txt", hunks: 1)]))
        let store = TestStore.marking(state)

        await store.pressSpace()
        try #require(store.state.diff.isSelectedFileCollapsed)

        await store.press(.l) { $0.setFocus(.diff) }
        // A viewed file's banners are landable, so the reviewer can walk them to unmark one — j
        // steps to the next banner instead of skipping the file; only a hunkless file,
        // steps to the next banner instead of skipping the file; only a hunkless file,
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        #expect(store.state.selectedFileID == "a.txt")
        #expect(store.state.diff.highlightedHunkID == 1)
    }

    // MARK: - Whatever is already staged opens as viewed

    @Test("Exactly the hunks that are already in the index open as viewed", .tags(.stagedOpensViewed))
    func stagedHunksOpenAsViewed() async throws {
        // What `git add -p` in a terminal left behind. There is no store of the app's own to read:
        // the streamed state carries it (ADR-005).
        var partly = changed("a.txt", hunks: 3)
        partly.setViewed(true, ofHunk: 0)
        partly.setViewed(true, ofHunk: 2)
        var whole = changed("b.txt", hunks: 2)
        whole.setViewed(true)
        let files = [partly, whole]
        let store = TestStore.marking(
            ReviewFeature.State(review: .demoRepository),
            .emitting([.success(files)])
        )

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.success) {
            $0.isLoading = false
            $0.apply(ChangeSet(files: files))
        }

        #expect(store.state.diff.viewedHunkIDs == [0, 2])
        #expect(store.state.fileTree.partiallyViewedFileIDs == ["a.txt"])
        #expect(store.state.fileTree.viewedFileIDs == ["b.txt"])
        // A judged hunk opens folded, which is the whole point of arriving viewed.
        #expect(store.state.diff.collapsedHunkIDs == [0, 2])
    }

    @Test("A hunk whose worktree content changes comes back unviewed; its neighbours keep their marks")
    func anEditedHunkComesBackUnviewed() async throws {
        var staged = file("a.txt", changing: ["first", "second", "third"])
        staged.setViewed(true)
        var edited = file("a.txt", changing: ["first", "second, edited", "third"])
        edited.setViewed(true, ofHunk: 0)
        edited.setViewed(true, ofHunk: 2)
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [staged]))
        let store = TestStore.marking(state, .emitting([.success([edited])]))

        try #require(store.state.diff.viewedHunkIDs == [0, 1, 2])

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: [edited])) }

        // Nothing resets anything: the worktree stopped matching the index over that hunk and git
        // says so. The earlier content stays staged until the hunk is re-marked.
        #expect(store.state.diff.viewedHunkIDs == [0, 2])
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    @Test("Staging in a terminal while the review is open moves the checkboxes")
    func anExternalStageMovesTheCheckboxes() async throws {
        let unstaged = [changed("a.txt", hunks: 2)]
        var staged = changed("a.txt", hunks: 2)
        staged.setViewed(true)
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: unstaged))
        let store = TestStore.marking(state, .emitting([.success([staged])]))

        try #require(store.state.fileTree.viewedFileCount == 0)

        await store.send(.onTask)
        // A `git add` that changes no diff *content* is precisely not nothing: staged-ness is part
        // of the state whose change is visible, so the watcher has to see the index too.
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: [staged])) }
        #expect(store.state.fileTree.viewedFileIDs == ["a.txt"])
    }

    @Test("A renamed file arrives with its mark, hunks or not")
    func aRenamedFileArrivesViewed() async throws {
        var renamed = file("new.txt", changing: ["changed 1", "changed 2"], change: .renamed(from: "old.txt"))
        renamed.setViewed(true)
        var moved = ChangedFile(path: "Assets/logo.png", change: .renamed(from: "Assets/icon.png"), diff: .binary)
        moved.isViewed = true
        let files = [moved, renamed]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("old.txt", hunks: 2)]))
        let store = TestStore.marking(state, .emitting([.success(files)]))

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files)) }

        // No migration to get right: the judgment moved with the content because the index entry
        // did (ADR-009, which retired the twin migration and re-signing).
        #expect(store.state.fileTree.viewedFileIDs == ["new.txt", "Assets/logo.png"])
    }

    @Test("Bringing the app forward does not resurrect a mark the reviewer removed")
    func unmarkingSurvivesAResubscription() async throws {
        let files = [changed("a.txt", hunks: 2)]
        let viewed = {
            var file = changed("a.txt", hunks: 2)
            file.setViewed(true)
            return file
        }()
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: files))
        // One answer per subscription start: a landed mark restarts the read, and what that read
        // finds is what the mark just wrote — so each emission agrees and changes nothing on
        // screen, which is the no-re-flow rule holding.
        let store = TestStore.marking(state, .rereading(LockIsolated([[viewed], files, files])))

        await store.pressSpace()
        await store.pressSpace()
        try #require(store.state.fileTree.viewedFileCount == 0)

        // `.onTask` re-fires whenever the app becomes active. The index is the only record, so a
        // re-read cannot union a stale set back over the reviewer's decision — and an unchanged
        // answer changes no state at all, hence no closure here.
        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success)
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    @Test("Space reaches a file with no hunks from the diff pane too")
    func spaceMarksAHunklessFileFromTheDiff() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [binary("icon.png")]))
        state.setFocus(.diff)
        let store = TestStore.marking(state)

        // There is no highlighted hunk to act on and no other key in this pane that could mark it,
        // so `Space` has to mean the file.
        await store.pressSpace()
        #expect(store.state.fileTree.viewedFileIDs == ["icon.png"])

        await store.pressSpace()
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    // MARK: - Regressions

    /// C2: a hunk split purely by index disagreement (ADR-009's "index-seam" case, no
    /// `sessionSplits` entry yet), marked uniform by `Space` on its last disagreeing run. The
    /// write must insert a stickiness anchor in the *same* reducer pass that writes `files`, or
    /// the state published between the two shows a hunk whose partition has already changed
    /// under the highlight — collapsing `atomOrder` out from under it and orphaning
    /// `highlightedLocation`, which then sends the next `j` rolling into another file entirely.
    @Test("A mark that keeps a seam split does not orphan the highlight or flicker-collapse it")
    func aMarkThatKeepsASeamSplitDoesNotOrphanTheHighlight() async throws {
        var file = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            hunk(id: 0, covering: 1...9, changing: [3, 6])
        ]))
        // Disagreement alone renders it split — no session pin yet (ADR-009).
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        state.diff.highlight(DiffFeature.HunkLocation(hunk: 0, run: 1))
        try #require(state.diff.isSplit(file.hunks[0], in: file))

        let store = TestStore.marking(state)
        await store.pressSpace()

        // Marking the last disagreeing run makes `viewedRuns` uniform — the write must have
        // planted a `sessionSplits` anchor, or the hunk would have stopped rendering split.
        let hunk = try #require(store.state.diff.selectedFile?.hunks.first)
        #expect(store.state.diff.isSplit(hunk, in: try #require(store.state.diff.selectedFile)))
        #expect(store.state.diff.atomOrder == [
            DiffFeature.HunkLocation(hunk: 0, run: 0),
            DiffFeature.HunkLocation(hunk: 0, run: 1)
        ])
        // The highlight is still a real member of `atomOrder` — never left pointing at a
        // location `clampHighlight` has not had a chance to correct.
        #expect(store.state.diff.atomOrder.contains { $0.hunk == store.state.diff.highlightedHunkID })

        // A further `j` has nowhere left within the file — it is already the last atom — so it
        // attempts a roll-over, which the single-file tree refuses: it must not land on another.
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested)
        await store.receive(\.diff.delegate.rollOverRequested)
        #expect(store.state.selectedFileID == "a.txt")
    }

    /// C3: an insert session pins the highlight (ADR-010) — a live update that empties the diff
    /// while the session is open must not reclamp it, since `apply` returns before touching
    /// selection or highlight whenever a session survives it.
    @Test("An update that empties the diff while a session is open leaves the pane where it was")
    func anEmptyingUpdateDoesNotReclampAnOpenSession() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        guard state.diff.highlightedHunkID != nil else {
            Issue.record("fixture has no highlighted hunk")
            return
        }
        state.enterInsert(todo: false)
        try? #require(state.diff.editor.session != nil)
        try? #require(state.diff.diffReveal != nil, "the session's own hunk is still live")

        let store = TestStore(initialState: state) { ReviewFeature() }
        await store.send(.changedFilesResponse(.success(ChangeSet(files: [])))) {
            $0.apply(ChangeSet(files: []))
        }

        // Nothing left to aim at — the hunk the session opened over is gone, and the card's own
        // backdrop hides the pane either way, so there is nothing to reveal (ADR-010).
        #expect(store.state.diff.diffReveal == nil)
        #expect(store.state.diff.editor.session != nil)
    }

    // MARK: - Isolated DiffFeature unit tests

    @Test("nextAtomRequested steps the highlight; running off the end delegates a roll-over")
    func isolatedNextAtomRequestedDelegatesRollOver() async {
        let file = changed("a.txt", hunks: 2)
        let files = [file]
        let selectedFileID = file.id
        let marksInFlight = Shared<Set<String>>(value: [])
        var state = DiffFeature.State(
            files: files,
            selectedFileID: selectedFileID,
            marksInFlight: marksInFlight,
            review: .demoRepository
        )
        state.highlight(0)
        let store = TestStore(initialState: state) { DiffFeature() }

        await store.send(.nextAtomRequested) { $0.highlight(1) }
        await store.send(.nextAtomRequested)
        await store.receive(\.delegate.rollOverRequested)
    }

    @Test("foldToggled folds the highlighted atom")
    func isolatedFoldToggled() async {
        let file = changed("a.txt", hunks: 1)
        let files = [file]
        let selectedFileID = file.id
        let marksInFlight = Shared<Set<String>>(value: [])
        var state = DiffFeature.State(
            files: files,
            selectedFileID: selectedFileID,
            marksInFlight: marksInFlight,
            review: .demoRepository
        )
        state.highlight(0)
        let store = TestStore(initialState: state) { DiffFeature() }

        #expect(store.state.collapsedHunkIDs.isEmpty)
        await store.send(.foldToggled) { $0.toggleHighlightedFold() }
        #expect(store.state.collapsedHunkIDs == [0])
    }

    @Test("scrollRequested accumulates the running total")
    func isolatedScrollRequested() async {
        let file = changed("a.txt", hunks: 1)
        let files = [file]
        let selectedFileID = file.id
        let marksInFlight = Shared<Set<String>>(value: [])
        let state = DiffFeature.State(
            files: files,
            selectedFileID: selectedFileID,
            marksInFlight: marksInFlight,
            review: .demoRepository
        )
        let store = TestStore(initialState: state) { DiffFeature() }

        await store.send(.scrollRequested(.down)) { $0.requestScroll(.down) }
        await store.send(.scrollRequested(.up)) { $0.requestScroll(.up) }
    }

    @Test("descendRequested expands a collapsed file rather than opening the line layer")
    func isolatedDescendExpandsCollapsedFile() async {
        var file = changed("a.txt", hunks: 1)
        file.setViewed(true)
        let files = [file]
        let selectedFileID = file.id
        let marksInFlight = Shared<Set<String>>(value: [])
        let state = DiffFeature.State(
            files: files,
            selectedFileID: selectedFileID,
            marksInFlight: marksInFlight,
            review: .demoRepository
        )
        #expect(state.isSelectedFileCollapsed)
        let store = TestStore(initialState: state) { DiffFeature() }

        await store.send(.descendRequested) { $0.expandSelectedFile() }
    }

    @Test("descendRequested on an open file enters the line layer and delegates")
    func isolatedDescendEntersLineMode() async {
        let file = changed("a.txt", hunks: 1)
        let files = [file]
        let selectedFileID = file.id
        let marksInFlight = Shared<Set<String>>(value: [])
        var state = DiffFeature.State(
            files: files,
            selectedFileID: selectedFileID,
            marksInFlight: marksInFlight,
            review: .demoRepository
        )
        state.highlight(0)
        let store = TestStore(initialState: state) { DiffFeature() }

        await store.send(.descendRequested) { $0.enterLineLayer() }
        await store.receive(\.delegate.enteredLineMode)
        #expect(store.state.lineMode != nil)
    }

    @Test("descendRequested refuses on a residue hunk: nothing on disk for a line cursor", .tags(.residueRows))
    func isolatedDescendRefusesOnResidue() async {
        let file = residueFile("a.txt")
        let files = [file]
        let selectedFileID = file.id
        let marksInFlight = Shared<Set<String>>(value: [])
        var state = DiffFeature.State(
            files: files,
            selectedFileID: selectedFileID,
            marksInFlight: marksInFlight,
            review: .demoRepository
        )
        state.highlight(0)
        let store = TestStore(initialState: state) { DiffFeature() }

        await store.send(.descendRequested)
        #expect(store.state.lineMode == nil)
    }

    // MARK: - The visible-row entry seed (issue #85)

    @Test("topRowChanged records what the view reports")
    func isolatedTopRowChanged() async {
        let file = changed("a.txt", hunks: 1)
        let marksInFlight = Shared<Set<String>>(value: [])
        let state = DiffFeature.State(
            files: [file],
            selectedFileID: file.id,
            marksInFlight: marksInFlight,
            review: .demoRepository
        )
        let store = TestStore(initialState: state) { DiffFeature() }

        await store.send(.topRowChanged(rowID("h0l3"))) { $0.topVisibleRowID = rowID("h0l3") }
        await store.send(.topRowChanged(nil)) { $0.topVisibleRowID = nil }
    }

    @Test("A live re-read of the same file keeps the reported top row; changing files clears it")
    func topVisibleRowIDSurvivesASameFileReRead() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1), changed("b.txt", hunks: 1)]))
        state.setFocus(.diff)
        state.diff.topVisibleRowID = rowID("h0l3")

        // The same files, re-read whole — a poll tick, or the optimistic write a mark makes.
        // Neither is the reviewer changing what they are looking at, so the row survives it —
        // `entryLine` re-validates the name against the re-read hunk regardless (ADR-003).
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1), changed("b.txt", hunks: 1)]))
        #expect(state.diff.topVisibleRowID == rowID("h0l3"))

        // Selecting a different file is the one write that still means it.
        state.selectFile("b.txt")
        #expect(state.diff.topVisibleRowID == nil)
    }

    // MARK: - The comment layer

    @Test("The layer opens over the selected file and takes that file's threads", .tags(.reviewComments))
    func theLayerOpensOverTheSelectedFile() async throws {
        var state = pullRequest(reviewing: [changed("a.txt"), changed("b.txt")])
        state.writeThreads([
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: []),
            ReviewThread(id: "T2", path: "b.txt", anchor: .file, comments: [])
        ])
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.diff(.commentsRequested))

        let comments = try #require(store.state.diff.comments)
        #expect(comments.path == "a.txt")
        #expect(comments.threads.map(\.id) == ["T1"])
    }

    @Test("A chip opens the layer on the thread it names, and a second press does not close it",
          .tags(.reviewComments))
    func aChipOpensTheThreadItNames() async throws {
        var state = pullRequest(reviewing: [changed("a.txt")])
        state.writeThreads([
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: []),
            ReviewThread(id: "T2", path: "a.txt", anchor: .line(2, side: .new), comments: [])
        ])
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.diff(.commentsOpened(selecting: "T2")))
        #expect(store.state.diff.comments?.selection == "T2")

        // `c` toggles; a chip does not — clicking the same thread twice would otherwise take the
        // remark off the screen the second time.
        await store.send(.diff(.commentsOpened(selecting: "T2")))
        #expect(store.state.diff.comments?.selection == "T2")

        // The jump bar's chip names no thread, and it does not close the layer either: the file's
        // chip and a line's answer to one rule.
        await store.send(.diff(.commentsOpened(selecting: nil)))
        #expect(store.state.diff.comments?.selection == "T2")
    }

    @Test("A chip clicked over a comment in flight keeps the words that are on their way",
          .tags(.reviewComments))
    func aChipKeepsTheCommentInFlight() async throws {
        var state = pullRequest(reviewing: [changed("a.txt")])
        state.writeThreads([
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: []),
            ReviewThread(id: "T2", path: "a.txt", anchor: .line(2, side: .new), comments: [])
        ])
        state.diff.openComments(selecting: "T1")
        var comments = try #require(state.diff.comments)
        comments.openDraft(replying: false, seedingHunk: nil, at: 1)
        comments.updateBody("on its way")
        let closed = comments.closeDraft()
        let annotation = try #require(closed)
        comments.beginSaving(annotation)
        state.diff.comments = comments
        // `⌘⏎` has closed the composer, so the chip is no longer silenced by a draft — and the
        // words exist nowhere but the pending entry.
        try #require(comments.hasDraft == false)
        try #require(comments.isSaving)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.diff(.commentsOpened(selecting: "T2")))

        #expect(store.state.diff.comments?.selection == "T2")
        #expect(store.state.diff.comments?.isSaving == true, "a rebuilt layer would drop the comment in flight")
    }

    @Test("A chip is silent while a draft is open, exactly as `c` is", .tags(.reviewComments))
    func aChipIsSilentOverADraft() async throws {
        var state = pullRequest(reviewing: [changed("a.txt")])
        state.writeThreads([
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: []),
            ReviewThread(id: "T2", path: "a.txt", anchor: .line(2, side: .new), comments: [])
        ])
        state.diff.openComments(selecting: "T1")
        state.diff.comments?.openDraft(replying: false, seedingHunk: nil, at: 1)
        try #require(state.diff.comments?.hasDraft == true)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.diff(.commentsOpened(selecting: "T2")))

        // Re-opening the layer would build a fresh one and take the words with it (ADR-010).
        #expect(store.state.diff.comments?.selection == "T1")
        #expect(store.state.diff.comments?.hasDraft == true)
    }

    @Test("A file with no comments still opens the layer — the empty state is how that is said")
    func anEmptyFileStillOpensTheLayer() async {
        let store = TestStore(initialState: pullRequest(reviewing: [changed("a.txt")])) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.diff(.commentsRequested))

        #expect(store.state.diff.comments?.threads.isEmpty == true)
        #expect(store.state.diff.comments?.content.entries.isEmpty == true)
    }

    @Test("Selecting another file closes the layer, draft and all")
    func aSelectionClosesTheLayer() async throws {
        var state = pullRequest(reviewing: [changed("a.txt"), changed("b.txt")])
        state.diff.toggleComments()
        state.diff.comments?.openDraft(replying: false, seedingHunk: nil, at: 1)
        try #require(state.diff.comments?.hasDraft == true)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.fileTree(.fileSelected("b.txt")))
        await store.settle()

        // A place *in* a file: leaving the file leaves the layer, exactly as it leaves the line
        // cursor.
        #expect(store.state.diff.comments == nil)
    }

    @Test("A layer whose file kept its threads survives a live update")
    func theLayerSurvivesAnUpdateThatKeptTheFile() throws {
        var state = pullRequest(reviewing: [changed("a.txt")])
        let thread = ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: [])
        state.writeThreads([thread])
        state.diff.toggleComments()
        try #require(state.diff.comments != nil)

        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1, text: "rewritten")], threads: [thread]))

        #expect(state.diff.comments?.threads.map(\.id) == ["T1"])
    }

    @Test("A layer opened on a file with no comments survives every poll that still finds none")
    func theEmptyLayerSurvivesAnUpdate() throws {
        var state = pullRequest(reviewing: [changed("a.txt")])
        state.diff.toggleComments()
        try #require(state.diff.comments != nil)

        state.apply(ChangeSet(files: [changed("a.txt")]))

        // "No comments on this file." is what `c` was pressed for, so a live update that still
        // finds none must not take it off the screen.
        #expect(state.diff.comments != nil)
    }

    @Test("A thread read that failed leaves the layer, and the comments in it, alone", .tags(.reviewComments))
    func aFailedThreadReadKeepsTheLayer() throws {
        var state = pullRequest(reviewing: [changed("a.txt")])
        state.writeThreads([ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: [])])
        state.diff.toggleComments()
        try #require(state.diff.comments != nil)

        state.apply(ChangeSet(files: [changed("a.txt")], notice: .commentsUnavailable, threads: nil))

        // What closes the layer is the thing being read going away, and a read that failed is not
        // that.
        #expect(state.diff.comments?.threads.map(\.id) == ["T1"])
    }

    @Test("A truncated pull request whose comments also failed keeps its open layer", .tags(.reviewComments))
    func aTruncatedListDoesNotCostTheLayer() throws {
        var state = pullRequest(reviewing: [changed("a.txt")])
        state.writeThreads([ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: [])])
        state.diff.toggleComments()
        try #require(state.diff.comments != nil)

        state.apply(ChangeSet(
            files: [changed("a.txt")],
            notice: .truncated(shown: 1, total: 700),
            threads: nil
        ))

        // The banner can say only one thing and here the file list wins it, so a layer guarded on
        // the notice would close on exactly the pull request most likely to hit this.
        #expect(state.notice == .truncated(shown: 1, total: 700))
        #expect(state.diff.comments?.threads.map(\.id) == ["T1"])
    }
}

// MARK: - Split hunks (ADR-009)

/// A hunk whose runs disagree with the index renders as its sub-hunks — no key makes one, the
/// seam does — and a run mark pins the family split for the session so marking never re-flows
/// the diff (absorbed from `ReviewSplitTests.swift`).
@Suite("Split hunks", .tags(.runSeam))
@MainActor
struct DiffSplitTests {
    /// One hunk, two runs: changes at lines 3 and 6, unchanged lines between.
    private func twoRunFile(_ path: String = "a.txt") -> ChangedFile {
        ChangedFile(path: path, change: .modified, diff: .text([
            hunk(id: 0, covering: 1...9, changing: [3, 6])
        ]))
    }

    /// The two-run file as `git add -p`'s `s` leaves it: the first run staged.
    private func seamedFile(_ path: String = "a.txt") -> ChangedFile {
        var file = twoRunFile(path)
        file.setViewed(true, ofRun: 0, inHunk: 0)
        return file
    }

    private func reviewing(_ file: ChangedFile) -> ReviewFeature.State {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        return state
    }

    private func location(_ hunk: DiffHunk.ID, run: Int? = nil) -> DiffFeature.HunkLocation {
        DiffFeature.HunkLocation(hunk: hunk, run: run)
    }

    // MARK: - The derived seam

    @Test("A seam on run boundaries renders split with no key pressed, staged run folded")
    func aDerivedSeamRendersSplit() {
        let state = reviewing(seamedFile())

        #expect(state.diff.atomOrder == [location(0, run: 0), location(0, run: 1)])
        // The staged run reads viewed *and folded* (one level down).
        #expect(state.diff.collapsedAtoms.contains(location(0, run: 0)))
        #expect(state.diff.collapsedAtoms.contains(location(0, run: 1)) == false)
    }

    @Test("Motion steps through sub-hunks like hunks")
    func motionWalksSubHunks() {
        var state = reviewing(seamedFile())
        #expect(state.diff.highlightedLocation == location(0, run: 0))

        state.diff.moveHighlight(by: 1)
        #expect(state.diff.highlightedLocation == location(0, run: 1))
        // The last atom of the last file: no wrap-around (ADR-003).
        state.diff.moveHighlight(by: 1)
        #expect(state.diff.highlightedLocation == location(0, run: 1))
        state.diff.moveHighlight(by: -1)
        #expect(state.diff.highlightedLocation == location(0, run: 0))
    }

    @Test("Space on a sub-hunk resolves to exactly that run")
    func markIntentAddressesTheRun() throws {
        let file = seamedFile()
        var state = reviewing(file)

        state.diff.highlight(location(0, run: 1))
        let marking = try #require(state.markIntent())
        #expect(marking.target == .run(file, file.hunks[0], 1))
        #expect(marking.viewed)

        state.diff.highlight(location(0, run: 0))
        let unmarking = try #require(state.markIntent())
        #expect(unmarking.target == .run(file, file.hunks[0], 0))
        // The viewed run's `Space` clears it — the toggle, per atom (ADR-009).
        #expect(unmarking.viewed == false)
    }

    @Test("Marking the last disagreeing run does not re-flow: the split is sticky")
    func stickinessSurvivesTheUniformingMark() {
        let file = seamedFile()
        var state = reviewing(file)
        state.diff.highlight(location(0, run: 1))

        state.applyMark(.run(file, file.hunks[0], 1), viewed: true)

        // The family is uniform now, but merging it here would pull the rows out from
        // under the cursor — the re-flow ADR-009 forbids. It heals on the next open.
        #expect(state.diff.atomOrder == [location(0, run: 0), location(0, run: 1)])
        #expect(state.diff.highlightedLocation == location(0, run: 1))
        #expect(state.diff.collapsedAtoms.contains(location(0, run: 0)))
        #expect(state.diff.collapsedAtoms.contains(location(0, run: 1)))
    }

    @Test("Residue's veto beats the sticky pin: the family renders whole so Space can flush")
    func aPoisonedHunkRendersWhole() {
        let file = seamedFile()
        var state = reviewing(file)
        state.applyMark(.run(file, file.hunks[0], 1), viewed: true)
        #expect(state.diff.atomOrder.count == 2)

        // The next emission carries the emptied stamp — the seam's veto (ADR-009).
        state.apply(ChangeSet(files: [poisoned(twoRunFile())]))

        // Whole, so `Space` resolves to the hunk and the flush can clear the residue; a
        // sticky pin holding it apart would leave a gap no gesture could reach.
        #expect(state.diff.atomOrder == [location(0)])
        #expect(state.diff.highlightedLocation == location(0))
    }

    // MARK: - Lifetimes of the sticky pin

    @Test("A pinned split survives a redelivery by its line anchors")
    func aPinnedSplitSurvivesARedelivery() {
        let file = seamedFile()
        var state = reviewing(file)
        state.diff.highlight(location(0, run: 1))
        state.applyMark(.run(file, file.hunks[0], 1), viewed: true)

        // What the watcher delivers after the mark: the family uniform in the index.
        var emitted = twoRunFile()
        emitted.setViewed(true)
        state.apply(ChangeSet(files: [emitted]))

        #expect(state.diff.atomOrder == [location(0, run: 0), location(0, run: 1)])
        #expect(state.diff.highlightedLocation == location(0, run: 1))
    }

    @Test("A narrower radius that re-cuts the hunk keeps every pinned piece split")
    func aNarrowerRadiusKeepsEveryPieceSplit() {
        var file = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            hunk(id: 0, covering: 1...17, changing: [3, 5, 12, 14])
        ]))
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = reviewing(file)
        // The mark pins one anchor per run — that is what the re-cut relies on.
        state.applyMark(.run(file, file.hunks[0], 1), viewed: true)
        #expect(state.diff.atomOrder.count == 4)

        // The narrower re-read cuts the hunk in two uniform halves; only the per-run
        // anchors keep the second piece split, its lines being nowhere near the first's.
        var narrowed = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            hunk(id: 0, covering: 2...6, changing: [3, 5]),
            hunk(id: 1, covering: 11...15, changing: [12, 14])
        ]))
        narrowed.setViewed(true, ofHunk: 0)
        state.apply(ChangeSet(files: [narrowed]))

        #expect(state.diff.atomOrder.count == 4)
    }

    @Test("An edit that shifts the file moves a uniform pin away; a live seam re-splits anywhere")
    func aShiftAboveDissolvesOnlyUniformPins() {
        let file = seamedFile()
        var state = reviewing(file)
        state.applyMark(.run(file, file.hunks[0], 1), viewed: true)

        // The same changes, ten lines further down, uniformly staged: every line anchor now
        // misses — line anchoring's named cost, and the edit that caused it re-flowed the
        // diff legitimately. The family heals into one viewed hunk.
        var shifted = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            hunk(id: 0, covering: 11...19, changing: [13, 16])
        ]))
        shifted.setViewed(true)
        state.apply(ChangeSet(files: [shifted]))
        #expect(state.diff.atomOrder == [location(0)])

        // A *mixed* family needs no pin: its seam rides in the stamp (ADR-009's derivation).
        var mixed = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            hunk(id: 0, covering: 11...19, changing: [13, 16])
        ]))
        mixed.setViewed(true, ofRun: 0, inHunk: 0)
        state.apply(ChangeSet(files: [mixed]))
        #expect(state.diff.atomOrder.count == 2)
    }

    @Test("A uniformly staged family opens whole on a fresh review")
    func aUniformFamilyOpensWhole() {
        // Nothing about a pin is stored anywhere (ADR-005): reopened, the derivation
        // alone speaks, and no seam holds a uniform family apart.
        var viewed = twoRunFile()
        viewed.setViewed(true)
        var reopened = ReviewFeature.State(review: .demoRepository)
        reopened.apply(ChangeSet(files: [viewed]))

        #expect(reopened.diff.atomOrder == [location(0)])
        #expect(reopened.diff.collapsedHunkIDs.contains(0))
    }

    @Test("A context step re-anchors the highlight onto the run it was on")
    func aContextStepReanchorsTheHighlightedRun() {
        // The middle run is removal-only: its anchor names the line after the gap it sits
        // in, the case whose resolution needs the one-wider bound.
        var file = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            DiffHunk(
                id: 0,
                oldStart: 1,
                oldCount: 7,
                newStart: 1,
                newCount: 6,
                heading: "",
                lines: [
                    .context(0, old: 1, new: 1, "one"),
                    .removal(1, old: 2, "two"),
                    .addition(2, new: 2, "TWO"),
                    .context(3, old: 3, new: 3, "three"),
                    .removal(4, old: 4, "four"),
                    .context(5, old: 5, new: 4, "five"),
                    .removal(6, old: 6, "six"),
                    .addition(7, new: 5, "SIX"),
                    .context(8, old: 7, new: 6, "seven")
                ]
            )
        ]))
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = reviewing(file)
        state.diff.moveHighlight(by: 1)
        #expect(state.diff.highlightedLocation == location(0, run: 1))

        state.stepContext(.widen)
        state.apply(ChangeSet(files: [file]))

        #expect(state.diff.highlightedLocation == location(0, run: 1))
    }

    @Test("i on a sub-hunk edits the whole parent hunk")
    func editorSpansTheWholeParentHunk() {
        var state = reviewing(seamedFile())
        state.diff.moveHighlight(by: 1)

        state.enterInsert()

        #expect(state.focus == .insert)
        // One part for the whole hunk: the run partition is bypassed while editing (ADR-010),
        // and the session itself is the card's, not the pane's.
        #expect(state.diff.hunkContents.map(\.id) == [rowID("h0")])
        #expect(state.diff.editorCard?.serial == 1)
    }

    /// The seam's veto, as the stream would deliver it: residue no run claims (ADR-009).
    private func poisoned(_ file: ChangedFile) -> ChangedFile {
        guard case .text(var hunks) = file.diff else { return file }
        for index in hunks.indices {
            hunks[index].hasIndexResidue = true
        }
        return ChangedFile(path: file.path, change: file.change, diff: .text(hunks))
    }

    // MARK: - Derivations around the atom

    @Test("Mixed runs read as an in-progress file")
    func mixedRunsShowInProgress() {
        let file = seamedFile()
        let state = reviewing(file)

        #expect(state.fileTree.partiallyViewedFileIDs.contains(file.id))
        #expect(state.fileTree.viewedFileIDs.contains(file.id) == false)
    }

    @Test("Enter folds one sub-hunk and leaves its sibling alone")
    func enterFoldsOneSubHunkOnly() {
        var state = reviewing(seamedFile())
        // The staged sub-hunk opens folded; `Enter` un-folds only it (per run).
        #expect(state.diff.collapsedAtoms == [location(0, run: 0)])

        state.diff.toggleHighlightedFold()
        #expect(state.diff.collapsedAtoms.isEmpty)

        state.diff.toggleHighlightedFold()
        #expect(state.diff.collapsedAtoms == [location(0, run: 0)])
    }

    @Test("A split hunk renders its seam once, and a collapsed sub-hunk keeps its lines clipped")
    func splitRowsRenderTheSeamOnce() {
        let state = reviewing(seamedFile())

        // Sub-hunk 0 is viewed and folded: its lines are clipped, not dropped, one edge
        // for that run alone. The separator opens sub-hunk 1, whose lines all render at full
        // height — the context between the runs appears exactly once, before the seam.
        // Two parts, one per run. Run 0 is viewed and folded, so it draws its header alone; run 1
        // draws every line it owns — the context between the runs belongs to exactly one of them.
        let parts = state.diff.hunkContents
        #expect(parts.map(\.id) == rowIDs(["h0r0", "h0r1"]))
        #expect(parts.map(\.isFolded) == [true, false])
        #expect(parts.first?.lines.map(\.line.id) == [0, 1, 2, 3, 4, 5])
        #expect(parts.last?.lines.map(\.line.id) == [6, 7, 8, 9, 10])
        #expect(parts.rowIDs == rowIDs(["h0r0", "h0r1", "h0l6", "h0l7", "h0l8", "h0l9", "h0l10"]))
    }

    @Test("The highlight bar spans the sub-hunk alone, and the diff scrolls to its seam")
    func selectionSpansTheSubHunk() {
        var state = reviewing(seamedFile())
        state.diff.highlight(location(0, run: 1))

        let rows = state.diff.hunkContents
        // Run 0's header stays unselected: the highlight is per atom, not per hunk (ADR-003).
        #expect(rows.map(\.selection) == [.unselected, .active])
        #expect(rows.last?.lines.allSatisfy { $0.selection == .active } == true)
        #expect(state.diff.diffReveal == DiffReveal(rowID: rowID("h0r1"), placement: .topEdge))
    }

    @Test("A stale run index drops instead of crashing or flipping a stranger")
    func aStaleRunMarkDrops() {
        var file = twoRunFile()
        let before = file
        file.setViewed(true, ofRun: 5, inHunk: 0)
        #expect(file == before)

        var state = reviewing(twoRunFile())
        state.applyMark(.run(twoRunFile(), twoRunFile().hunks[0], 5), viewed: true)
        #expect(state.fileTree.viewedFileIDs.isEmpty)
        #expect(state.fileTree.partiallyViewedFileIDs.isEmpty)
    }
}

// MARK: - Direct-state test helpers

extension ReviewFeature.State {
    /// `Space`, both halves of it, without a store: the production `applyMark` itself, so a
    /// change to it cannot pass unnoticed here.
    @discardableResult
    mutating func markThroughSeam() -> Bool {
        guard let intent = markIntent() else { return false }
        applyMark(intent.target, viewed: intent.viewed)
        return true
    }

    /// The direct-state equivalent of the old single-state `moveHighlight(by:)`, confined to
    /// atoms within the selected file — used only by tests that never cross a file boundary,
    /// where the roll-over delegate the production reducer would send here is out of scope.
    mutating func moveHighlight(by offset: Int) {
        diff.moveHighlight(by: offset)
    }

    /// The direct-state equivalent of the old `enterInsert(todo:)`: resolves the hunk the same
    /// way the parent does before translating `i`/`t` into the editor's own action, and stitches
    /// the content the read would have answered with (ADR-010).
    mutating func enterInsert(todo: Bool = false) {
        guard let hunkID = diff.lineMode?.hunkID ?? diff.highlightedHunkID,
              let file = diff.selectedFile,
              let content = try? stitchedContent(of: file.path, in: [file])
        else { return }
        diff.editor.enterInsert(todo: todo, hunkID: hunkID, at: diff.lineMode?.cursor, content: content)
        // The parent's own reaction to `.editor(.delegate(.entered))` — held by convention, not
        // by the compiler (`focus == .insert ⟺ diff.editor.session != nil`).
        guard diff.editor.session != nil else { return }
        setFocus(.insert)
    }
}

extension DiffFeature.State {
    /// The direct-state equivalent of the old `moveHighlight(by:)`, confined to atoms within the
    /// selected file (see `ReviewFeature.State.moveHighlight(by:)` above).
    mutating func moveHighlight(by offset: Int) {
        let order = atomOrder
        guard let location = highlightedLocation, let index = order.firstIndex(of: location),
              order.indices.contains(index + offset) else { return }
        highlight(order[index + offset])
    }
}
