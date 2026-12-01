import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import Testing

@testable import ReviewUI

/// Settings ▸ Navigation ▸ Move on after marking: a mark that ticks something off spends one step
/// of the motion the mode already has.
///
/// `.dependencies` quarantines the app-storage key from every other suite — without it the writes
/// below would leave the switch on for every state built after them.
@Suite("Mark advance", .dependencies)
@MainActor
struct MarkAdvanceTests {
    // MARK: - With the switch on

    @Test("Space on a file row marks it and lands on the next file", .tags(.markAdvanceSetting))
    func fileModeStepsToTheNextFile() async {
        let store = TestStore.marking(movingOn(on: [changed("a.txt"), changed("b.txt")]))

        await store.pressSpace()

        #expect(store.state.fileTree.viewedFileIDs == ["a.txt"])
        #expect(store.state.selectedFileID == "b.txt")
        #expect(store.state.focus == .fileList)
    }

    @Test("Space on the last file marks it and moves nothing", .tags(.markAdvanceSetting))
    func fileModeStopsAtTheLastFile() async {
        var state = movingOn(on: [changed("a.txt"), changed("b.txt")])
        state.selectFile("b.txt")
        let store = TestStore.marking(state)

        await store.pressSpace()

        #expect(store.state.fileTree.viewedFileIDs == ["b.txt"])
        #expect(store.state.selectedFileID == "b.txt")
    }

    @Test("Space on the highlighted hunk marks it and lands on the next atom", .tags(.markAdvanceSetting))
    func hunkModeStepsToTheNextAtom() async {
        var state = movingOn(on: [changed("a.txt", hunks: 3)])
        state.setFocus(.diff)
        let store = TestStore.marking(state)

        await store.pressSpace()

        // The fold comes from the target the press captured, not from where the highlight ended up.
        #expect(store.state.diff.viewedHunkIDs == [0])
        #expect(store.state.diff.highlightedHunkID == 1)
        #expect(store.state.focus == .diff)
    }

    @Test("Space on a file's last hunk lands on the next file's first", .tags(.markAdvanceSetting))
    func hunkModeRollsOverIntoTheNextFile() async {
        var state = movingOn(on: [changed("a.txt", hunks: 2), changed("b.txt", hunks: 2)])
        state.setFocus(.diff)
        state.diff.highlight(1)
        let store = TestStore.marking(state)

        await store.pressSpace()

        #expect(store.state.selectedFileID == "b.txt")
        #expect(store.state.diff.highlightedHunkID == 0)
    }

    @Test("Space on the last hunk of the last file moves nothing", .tags(.markAdvanceSetting))
    func hunkModeStopsAtTheEndOfTheReview() async {
        var state = movingOn(on: [changed("a.txt", hunks: 2)])
        state.setFocus(.diff)
        state.diff.highlight(1)
        let store = TestStore.marking(state)

        await store.pressSpace()

        #expect(store.state.selectedFileID == "a.txt")
        #expect(store.state.diff.highlightedHunkID == 1)
    }

    @Test("Space in the line layer stages the line and lands on the next change", .tags(.markAdvanceSetting))
    func lineModeStepsToTheNextChangeLine() async {
        var state = movingOn(on: [twoRunFile()])
        state.setFocus(.diff)
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        let store = TestStore.marking(state)

        await store.pressSpace()

        #expect(store.state.focus == .lines)
        #expect(store.state.diff.lineMode?.cursor == 3)
    }

    @Test("The line cursor stays inside the hunk at its last change", .tags(.markAdvanceSetting))
    func lineModeClampsAtTheHunksEnd() async {
        var state = movingOn(on: [twoRunFile()])
        state.setFocus(.diff)
        state.diff.enterLineLayer()
        state.setFocus(.lines)
        // The hunk's last change line: the advance clamps here rather than rolling into the next.
        state.diff.lineMode?.moveCursor(by: 3)
        let store = TestStore.marking(state)

        await store.pressSpace()

        #expect(store.state.focus == .lines)
        #expect(store.state.diff.lineMode?.cursor == 7)
    }

    @Test("Taking a mark back moves nothing, in every mode", .tags(.markAdvanceSetting))
    func unmarkingNeverMoves() async {
        var files = movingOn(on: [changed("a.txt"), changed("b.txt")])
        files.setFocus(.fileList)
        let fileStore = TestStore.marking(files)

        await fileStore.pressSpace()
        #expect(fileStore.state.selectedFileID == "b.txt")
        // The second press un-marks `b.txt`, which was never viewed — so it lands as an unmark on
        // the file the advance moved to, and that must not move again.
        await fileStore.pressSpace()
        #expect(fileStore.state.selectedFileID == "b.txt")

        var hunks = movingOn(on: [changed("c.txt", hunks: 3)])
        hunks.setFocus(.diff)
        hunks.diff.highlight(1)
        let hunkStore = TestStore.marking(hunks)

        await hunkStore.pressSpace()
        #expect(hunkStore.state.diff.highlightedHunkID == 2)
        await hunkStore.pressSpace()
        #expect(hunkStore.state.diff.highlightedHunkID == 2)
    }

    @Test("A refused mark springs its fold back but keeps the step already spent", .tags(.markAdvanceSetting))
    func aRefusedMarkKeepsTheStepItAlreadySpent() async {
        let refusal = ReviewError.markRefused(path: "a.txt", reason: "it has unresolved merge conflicts.")
        let store = TestStore(initialState: movingOn(on: [changed("a.txt"), changed("b.txt")])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter.setViewed = { _, _, _ in throw refusal }
        }
        store.exhaustivity = .off

        await store.send(.keyPressed(KeyInput(.space)))
        await store.finish()
        await store.skipReceivedActions()

        // The step was spent optimistically, before the seam had a chance to refuse it — only
        // the checkbox it acknowledged springs back.
        #expect(store.state.fileTree.viewedFileCount == 0)
        #expect(store.state.selectedFileID == "b.txt")
        #expect(
            store.state.marking.markFailureBanner
                == MarkFailureContent(path: "a.txt", detail: "it has unresolved merge conflicts.")
        )
    }

    // MARK: - The step falls with the press; the seam settles the checkmark on its own time

    @Test("Space steps to the next file before the write to this one has landed", .tags(.markAdvanceSetting))
    func theStepFallsBeforeTheWriteLands() async {
        let files = [changed("a.txt"), changed("b.txt")]
        // The write to "a.txt" is held open, so it is still in flight when the step is asserted.
        let held = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.setViewed = { _, _, _ in for await _ in held.stream { break } }
        let store = TestStore(initialState: movingOn(on: files)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.send(.keyPressed(KeyInput(.space)))
        // The step itself is an action the seam never sees, so it has to be waited for
        // explicitly — nothing else in this test touches the store meanwhile to flush it.
        await store.receive(\.marking.delegate.began)

        // A pull request's round trip, or a slow index write, must never stall the motion.
        #expect(store.state.selectedFileID == "b.txt")

        held.continuation.finish()
        await store.finish()
    }

    @Test("Space on a hunk steps as soon as the mark begins, before the seam is asked at all", .tags(.markAdvanceSetting))
    func theStepFallsWithTheBegunMark() async {
        let files = [changed("a.txt"), changed("b.txt")]
        let store = TestStore.marking(movingOn(on: files))
        store.exhaustivity = .off

        await store.send(.marking(.delegate(.began(.file(files[0]), viewed: true))))
        await store.finish()

        #expect(store.state.selectedFileID == "b.txt")
    }

    @Test("A refusal carries no step of its own — whatever `.began` already spent is all there is", .tags(.markAdvanceSetting))
    func aRefusalCarriesNoStepOfItsOwn() async {
        let files = [changed("a.txt"), changed("b.txt")]
        let store = TestStore.marking(movingOn(on: files))
        store.exhaustivity = .off

        await store.send(.marking(.delegate(.refused(.file(files[0])))))
        await store.finish()

        #expect(store.state.selectedFileID == "a.txt")
    }

    // MARK: - Holding Space marches rather than toggling one hunk

    @Test("Holding Space marches through the files without waiting on the seam", .tags(.markAdvanceSetting))
    func holdingSpaceMarchesThroughTheFiles() async {
        let files = [changed("a.txt"), changed("b.txt")]
        let store = TestStore(initialState: movingOn(on: files)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = ReviewAdapter.quiet.takingMarks()
        }
        store.exhaustivity = .off

        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.marking.delegate.began)
        #expect(store.state.selectedFileID == "b.txt")

        await store.send(.keyPressed(KeyInput(.space)))
        await store.skipReceivedActions()
        #expect(store.state.fileTree.viewedFileIDs == ["a.txt", "b.txt"])
    }

    // MARK: - With the switch off

    @Test("Off, Space leaves the selection, the highlight and the cursor alone", .tags(.markAdvanceSetting))
    func offNothingMoves() async {
        let fileStore = TestStore.marking(movingOff(on: [changed("a.txt"), changed("b.txt")]))
        await fileStore.pressSpace()
        #expect(fileStore.state.fileTree.viewedFileIDs == ["a.txt"])
        #expect(fileStore.state.selectedFileID == "a.txt")

        var hunks = movingOff(on: [changed("c.txt", hunks: 3)])
        hunks.setFocus(.diff)
        hunks.diff.highlight(1)
        let hunkStore = TestStore.marking(hunks)
        await hunkStore.pressSpace()
        #expect(hunkStore.state.diff.highlightedHunkID == 1)
        #expect(hunkStore.state.focus == .diff)

        var lines = movingOff(on: [twoRunFile()])
        lines.setFocus(.diff)
        lines.diff.enterLineLayer()
        lines.setFocus(.lines)
        let lineStore = TestStore.marking(lines)
        await lineStore.pressSpace()
        #expect(lineStore.state.diff.lineMode?.cursor == 2)
        #expect(lineStore.state.focus == .lines)
    }

    // MARK: - With the filter on as well (issue #109)

    @Test(
        "The advance and the filter hold together: no row vanishes under the press that ticked it",
        .tags(.fileFilter, .markAdvanceSetting)
    )
    func theAdvanceNeverMakesARowVanish() async throws {
        var state = movingOn(on: [changed("a.txt"), changed("b.txt"), changed("c.txt")])
        state.fileTree.toggleFilter()
        let store = TestStore.marking(state)

        await store.pressSpace()

        // The exemption is set by the write that made the file viewed, and the advance follows it,
        // so the row never left the list.
        #expect(store.state.selectedFileID == "b.txt")
        #expect(store.state.fileTree.lastMarkedFileID == "a.txt")
        #expect(store.state.fileTree.fileContents.compactMap(\.listedFileID) == ["a.txt", "b.txt", "c.txt"])

        await store.pressSpace()

        // The exemption moves to the second file and the first drops out — one row leaves, and it is
        // the one above the cursor's predecessor, not the cursor's own.
        #expect(store.state.selectedFileID == "c.txt")
        #expect(store.state.fileTree.lastMarkedFileID == "b.txt")
        #expect(store.state.fileTree.fileContents.compactMap(\.listedFileID) == ["b.txt", "c.txt"])

        await store.press(.f) { $0.fileTree.toggleFilter() }
        #expect(store.state.fileTree.lastMarkedFileID == nil)

        await store.press(.f) { $0.fileTree.toggleFilter() }

        // Entering the filtered list again is a fresh question: the exemption is gone with it.
        #expect(store.state.fileTree.fileOrder == ["c.txt"])
        #expect(store.state.selectedFileID == "c.txt")
    }

    // MARK: - Fixtures

    private func twoRunFile(_ path: String = "a.txt") -> ChangedFile {
        ChangedFile(path: path, change: .modified, diff: .text([hunk(id: 0, covering: 1...9, changing: [3, 6])]))
    }

    /// A loaded review with the switch written on, through the shared store the pane writes.
    private func movingOn(on files: [ChangedFile]) -> ReviewFeature.State {
        let state = reviewing(files)
        state.$movesOnAfterMarking.withLock { $0 = true }
        return state
    }

    /// A loaded review with the switch written off — `reviewing(_:)`'s own default since the
    /// switch now ships on, spelled out here for the section that is actually testing it.
    private func movingOff(on files: [ChangedFile]) -> ReviewFeature.State {
        let state = reviewing(files)
        state.$movesOnAfterMarking.withLock { $0 = false }
        return state
    }
}
