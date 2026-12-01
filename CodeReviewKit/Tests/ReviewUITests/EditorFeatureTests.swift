import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import Models
import Testing

@testable import ReviewUI

/// `i`/`t`, the buffer, undo, and the two endpoints a commit can reach — a file write over a
/// working tree, a review comment over a pull request. Split out of `ReviewFeatureTests.swift`
/// alongside the six-feature split; the fixtures below it stay there, reachable
/// module-wide.
@Suite("Editor feature")
@MainActor
struct EditorFeatureTests {
    // MARK: - Editing

    @Test("i opens insert with the cursor on the hunk's first changed line, leaving highlight and selection")
    func iOpensInsertOnTheFirstChangedLine() async throws {
        let fixture = hunked(lines: [
            .context(0, old: 1, new: 1, "line 1"),
            .removal(1, old: 2, "old line"),
            .addition(2, new: 2, "new line"),
            .context(3, old: 3, new: 3, "line 3")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()

        let session = try #require(store.state.diff.editor.session)
        // The new-side slice: context and additions in order, removals stay outside it.
        #expect(session.buffer == "line 1\nnew line\nline 3")
        #expect(session.originalLines == ["line 1", "new line", "line 3"])
        #expect(session.lines == 1..<4)
        #expect(session.cursorLine == 1)
        #expect(session.hasTrailingNewline)
        #expect(store.state.focus == .insert)
        #expect(store.state.selectedFileID == "Sources/App.swift")
        #expect(store.state.diff.highlightedHunkID == 0)
    }

    @Test("i in hunk mode with a top visible row opens the session at that line", .tags(.lineAnchoredEdit))
    func iOpensAtTheTopVisibleRow() async throws {
        let fixture = ChangedFile(
            path: "a.txt",
            change: .modified,
            diff: .text([hunk(id: 0, covering: 1...9, changing: [3, 6])])
        )
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        // Line 4, a context row between the two changes: the seed is the next change past it.
        state.diff.topVisibleRowID = rowID("h0l4")
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()

        let session = try #require(store.state.diff.editor.session)
        #expect(session.cursorLine == 5)
    }

    @Test("t in hunk mode with a top visible row seeds the marker at that line", .tags(.lineAnchoredEdit))
    func tSeedsTheMarkerAtTheTopVisibleRow() async throws {
        let fixture = ChangedFile(
            path: "a.txt",
            change: .modified,
            diff: .text([hunk(id: 0, covering: 1...9, changing: [3, 6])])
        )
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        state.diff.topVisibleRowID = rowID("h0l4")
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.settle()

        let session = try #require(store.state.diff.editor.session)
        #expect(session.markerLineIndex == 5)
        #expect(session.cursorLine == 5)
    }

    @Test(
        "On a split hunk, i and t agree with l: both land inside the highlighted run, never a sibling's",
        .tags(.lineAnchoredEdit)
    )
    func iAndTAgreeWithLOnASplitHunk() async throws {
        var file = ChangedFile(
            path: "a.txt",
            change: .modified,
            diff: .text([hunk(id: 0, covering: 1...9, changing: [3, 6])])
        )
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        state.diff.highlight(DiffFeature.HunkLocation(hunk: 0, run: 1))
        // Line 0 sits inside run 0 — outside the highlighted run 1, which is what run 0 being
        // staged sets up: an unclamped search would find it and answer with run 0's change.
        state.diff.topVisibleRowID = rowID("h0l0")

        var lineModeState = state
        lineModeState.diff.enterLineLayer()
        #expect(lineModeState.diff.lineMode?.cursor == 6, "l lands on run 1's own first change")

        let insertStore = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([file])
        }
        insertStore.exhaustivity = .off
        await insertStore.press(.i)
        await insertStore.settle()
        #expect(insertStore.state.diff.editor.session?.cursorLine == 5, "i agrees with l, not with run 0")

        let todoStore = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([file])
        }
        todoStore.exhaustivity = .off
        await todoStore.press(.t)
        await todoStore.settle()
        #expect(todoStore.state.diff.editor.session?.markerLineIndex == 5, "t agrees with l, not with run 0")
    }

    @Test("The no-newline marker is structure, not content, and turns the trailing-newline flag off")
    func theNoNewlineMarkerIsNotContent() async throws {
        let fixture = hunked(lines: [
            .removal(0, old: 1, "old ending"),
            .addition(1, new: 1, "new ending"),
            .noNewline(2)
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()

        let session = try #require(store.state.diff.editor.session)
        #expect(session.buffer == "new ending")
        #expect(session.hasTrailingNewline == false)
    }

    @Test("A pure deletion puts the cursor on the boundary where the removed content was")
    func aPureDeletionPutsTheCursorOnTheBoundary() async throws {
        let fixture = hunked(lines: [
            .context(0, old: 1, new: 1, "before"),
            .removal(1, old: 2, "removed"),
            .context(2, old: 3, new: 2, "after")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()

        let session = try #require(store.state.diff.editor.session)
        #expect(session.buffer == "before\nafter")
        #expect(session.lines == 1..<3)
        // The same rule as `DiffHunk.anchorLine`: the line after the last one that
        // still has a new-side number.
        #expect(session.cursorLine == 1)
    }

    @Test("i and t do nothing on a binary file")
    func editIsANoOpOnABinaryFile() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [binary("icon.png")]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.press(.t)
        await store.settle()
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.focus == .diff)
    }

    @Test("i on a folded hunk opens the editor over its slice")
    func editOpensOnAFoldedHunk() async throws {
        let fixture = changed("a.txt")
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.markThroughSeam()
        state.setFocus(.diff)
        // Folded, not gone: the banner is landable and editing a judged hunk is the
        // "mark, look again, edit" loop — the fold is no barrier.
        try #require(state.diff.collapsedHunkIDs == [0])
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()

        // The buffer comes from the hunk's slice regardless of the fold, and the mark
        // resets on commit anyway (ADR-009).
        let session = try #require(store.state.diff.editor.session)
        #expect(session.buffer == "changed 1")
        #expect(store.state.focus == .insert)
    }

    @Test("i and t do nothing on a clean working tree")
    func editIsANoOpOnACleanTree() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: []))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.press(.t)
        await store.settle()
        #expect(store.state.diff.editor.session == nil)
    }

    @Test("i and t in file-mode still need a file, and there is none on a clean tree")
    func editIsANoOpFromAnEmptyFileList() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: []))
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(settling: .i)
        await store.press(settling: .t)

        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.diff.editor.editFailureBanner == nil)
        #expect(store.state.focus == .fileList)
    }

    @Test("i and t do nothing on a hunk with no new side")
    func editIsANoOpWithoutANewSide() async {
        let fixture = hunked(lines: [.removal(0, old: 1, "gone")])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        // There is nothing to put a cursor into, and "editing" it would write content
        // git says was removed.
        await store.press(.i)
        await store.settle()
        await store.press(.t)
        await store.settle()
        #expect(store.state.diff.editor.session == nil)
    }

    @Test("i and t do nothing on a deleted file")
    func editIsANoOpOnADeletedFile() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [hunked("gone.txt", change: .deleted, lines: [
            .context(0, old: 1, new: 1, "kept"),
            .removal(1, old: 2, "gone")
        ])]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        // Editing a file git shows as deleted would re-create it.
        await store.press(.i)
        await store.settle()
        await store.press(.t)
        await store.settle()
        #expect(store.state.diff.editor.session == nil)
    }

    @Test("i and t do not open a second session while a commit is in flight")
    func editIsANoOpWhileACommitIsInFlight() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file("a.txt", changing: ["changed 1"])]))
        state.setFocus(.diff)
        // The milliseconds between Esc and the seam's answer, frozen: the commit has
        // left insert, but `.editApplied` has not landed yet.
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        state.diff.editor.updateBuffer("edited")
        state.diff.editor.commitBuffer()
        // `.delegate(.exited)`'s half of leaving insert, replicated here since this fixture
        // stops short of the store: focus returns to the layer the session was opened from
        // even though the write — and `isSettlingEdit` — is still in flight.
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        // A second session over a hunk the write is about to invalidate must not open.
        await store.press(.i)
        await store.settle()
        await store.press(.t)
        await store.settle()
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.focus == .diff)
    }

    @Test("A second session stays refused until the diff the write produced is on screen")
    func noSecondSessionUntilTheWrittenDiffLands() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file("a.txt", changing: ["first", "second"])]))
        state.setFocus(.diff)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        state.diff.editor.updateBuffer("edited")
        state.diff.editor.commitBuffer()
        // The seam has answered. The re-diff is a subprocess round trip behind it, so what is
        // on screen is still the slice the write invalidated (ADR-010).
        _ = state.diff.editor.finishCommit(.written(inverse: FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["first"],
            expecting: ["edited"],
            hasTrailingNewline: true
        )))
        state.diff.highlight(1)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        #expect(state.diff.editor.session == nil)

        state.apply(ChangeSet(files: [file("a.txt", changing: ["edited", "second"])]))
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        #expect(state.diff.editor.session != nil)
    }

    @Test("An undo failure with nothing in flight is ignored, as its three siblings are")
    func aStrayUndoFailureIsIgnored() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file("a.txt", changing: ["first"])]))

        // Reachable because `ifLet` cancels a child's effects only when the child goes to `nil`,
        // and `repositoryOpened` swaps the review in place: the previous repository's write can
        // still answer into the review that replaced it. Unguarded, it would raise a banner
        // naming a file this review never showed, and unlock a session it is not entitled to.
        state.diff.editor.rejectUndo(with: ReviewError.editConflicted(path: "a.txt"))

        #expect(state.diff.editor.inFlightEdit == nil)
        #expect(state.diff.editor.editFailure == nil)
        #expect(state.diff.editor.isSettlingEdit == false)
    }

    @Test("A re-anchor owed while a session is open is spent on the update after it")
    func aPinnedSessionKeepsTheHighlightAnchor() throws {
        let widened = [file("a.txt", changing: ["a", "b"], startingAt: 15)]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file("a.txt", changing: ["one", "two", "three"])]))
        state.setFocus(.diff)
        state.diff.highlight(2)
        // Widening remembers the highlight by line, because the wider read may merge the hunk
        // it sits in (ADR-003).
        let steppedTheContext = state.stepContext(.widen)
        try #require(steppedTheContext)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        // The widened answer lands while the session pins the highlight to its own hunk, so
        // the anchor is still owed when the session ends.
        state.apply(ChangeSet(files: widened))
        try #require(state.diff.highlightedHunkID == 2)
        state.diff.editor.commitBuffer()
        state.apply(ChangeSet(files: widened))

        // Line 21 falls in the second widened hunk. A dropped anchor would leave the clamp's
        // answer — the first one — instead.
        #expect(state.diff.highlightedHunkID == 1)
    }

    @Test("⌘⏎ commits the buffer, the diff re-renders and the edited hunk returns to unmarked")
    func savingCommitsAndTheEditedHunkReturnsUnmarked() async {
        let edits = LockIsolated<[FileEdit]>([])
        // What the seam reports after the write: the edited hunk's worktree content no longer
        // matches the index, the untouched one still does. Nothing unstaged anything — a worktree
        // write cannot (ADR-009).
        var edited = file("a.txt", changing: ["first, edited", "second"])
        edited.setViewed(true, ofHunk: 1)
        let after = [edited]
        let rereads = LockIsolated([after])
        var staged = file("a.txt", changing: ["first", "second"])
        staged.setViewed(true)
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [staged]))
        state.setFocus(.diff)
        state.diff.highlight(0)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(rereads: rereads, edits: edits, reading: [staged])
        }
        store.exhaustivity = .off

        // The whole file now, not the hunk's slice: the two hunks are ten lines apart, so the
        // stitched buffer carries the blank filler between them too (ADR-010).
        let filler = Array(repeating: "", count: 9)
        let originalWhole = ["first"] + filler + ["second"]
        let editedWhole = ["first, edited"] + filler + ["second"]

        await store.press(.i)
        await store.settle()
        try? #require(store.state.diff.editor.session?.originalLines == originalWhole)
        await store.send(.diff(.editor(.bufferChanged(editedWhole.joined(separator: "\n"))))) {
            $0.diff.editor.updateBuffer(editedWhole.joined(separator: "\n"))
        }
        await store.press(.return, .command)
        // Here and below: `\.diff.editor.editApplied.success` crashes the Swift 6 compiler (a key
        // path into `Result<Void, _>`), so the arm is pinned by what only a refusal leaves behind.
        await store.receive(\.diff.editor.editApplied)
        #expect(store.state.diff.editor.editFailureBanner == nil)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        #expect(edits.value == [
            FileEdit(path: "a.txt", lines: 1..<12, replacement: editedWhole, expecting: originalWhole, hasTrailingNewline: true)
        ])
        // Focus returns to normal mode in the diff — not to the file list.
        #expect(store.state.focus == .diff)
        #expect(store.state.diff.editor.session == nil)
        // The highlight re-anchors onto the edited region by line (ADR-003).
        #expect(store.state.diff.highlightedHunkID == 0)
        // The edited hunk stopped matching the index; the untouched one keeps its judgment. The
        // earlier content stays staged until the hunk is re-marked (ADR-009).
        #expect(store.state.diff.viewedHunkIDs == [1])
        #expect(store.state.diff.editor.pendingUndo == FileEdit(
            path: "a.txt",
            lines: 1..<12,
            replacement: originalWhole,
            expecting: editedWhole,
            hasTrailingNewline: true
        ))
    }

    @Test("Esc throws the typed edit away, and nothing reaches the file", .tags(.editSession))
    func escapeDiscardsTheTypedEdit() async {
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        // The unimplemented `write` fails this test loudly if anything is written.
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("thrown away")))) { $0.diff.editor.updateBuffer("thrown away") }
        await store.press(.escape)
        await store.settle()

        // Immediate and silent: no confirmation, and nothing kept behind a banner — the reviewer
        // said they meant none of it (ADR-010).
        #expect(store.state.focus == .diff)
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.diff.editor.rejectedBuffer == nil)
        #expect(store.state.diff.editor.pendingUndo == nil)
    }

    @Test("Saving an untouched buffer writes nothing and returns to the diff")
    func anUnchangedBufferWritesNothing() async {
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        // The unimplemented `write` fails this test loudly if any effect fires.
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.press(.return, .command)
        await store.settle()

        #expect(store.state.focus == .diff)
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.diff.editor.pendingUndo == nil)
    }

    @Test("A refused commit still exits insert, with the reviewer's text preserved", .tags(.editFailure))
    func aRefusedCommitExitsWithTheTextPreserved() async {
        let error = ReviewError.editConflicted(path: "a.txt")
        let files = [file("a.txt", changing: ["changed 1"])]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: files))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(failure: error, reading: files)
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("what I typed")))) { $0.diff.editor.updateBuffer("what I typed") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied) { $0.diff.editor.rejectCommit(with: error) }

        #expect(store.state.focus == .diff)
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.diff.editor.rejectedBuffer == "what I typed")
        #expect(store.state.diff.editor.editFailure == error.localizedDescription)
        // The file was untouched, so the diff on screen is still the truth.
        #expect(store.state.files == files)
    }

    @Test("A file that cannot round-trip is refused with its own message, not a stale-content one")
    func anUnrepresentableFileHasItsOwnMessage() async {
        let error = ReviewError.editUnrepresentable(path: "a.txt")
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(failure: error, reading: [fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("typed")))) { $0.diff.editor.updateBuffer("typed") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied) { $0.diff.editor.rejectCommit(with: error) }

        #expect(store.state.diff.editor.editFailure == error.localizedDescription)
        // "This file can't be edited here", not a lying "content changed underneath".
        #expect(error.localizedDescription != ReviewError.editConflicted(path: "a.txt").localizedDescription)
    }

    @Test("The rejected buffer clears when the next session opens")
    func theRejectedBufferClearsOnTheNextSession() async throws {
        let error = ReviewError.editConflicted(path: "a.txt")
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(failure: error, reading: [fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("typed")))) { $0.diff.editor.updateBuffer("typed") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied) { $0.diff.editor.rejectCommit(with: error) }
        try #require(store.state.diff.editor.rejectedBuffer != nil)

        await store.press(.i)
        await store.settle()
        #expect(store.state.diff.editor.rejectedBuffer == nil)
        #expect(store.state.diff.editor.editFailure == nil)

        // The freshly opened session still has to be committed or discarded.
        await store.press(.escape)
        await store.settle()
    }

    @Test("The rejected buffer clears when the selection changes")
    func theRejectedBufferClearsOnASelectionChange() async throws {
        let error = ReviewError.editConflicted(path: "a.txt")
        let files = [file("a.txt", changing: ["changed 1"]), changed("b.txt")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: files))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(failure: error, reading: files)
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("typed")))) { $0.diff.editor.updateBuffer("typed") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied) { $0.diff.editor.rejectCommit(with: error) }
        try #require(store.state.diff.editor.rejectedBuffer != nil)

        await store.send(.fileTree(.fileSelected("b.txt")))
        await store.settle()
        #expect(store.state.focus == .fileList)
        #expect(store.state.selectedFileID == "b.txt")
        #expect(store.state.diff.editor.rejectedBuffer == nil)
        #expect(store.state.diff.editor.editFailure == nil)
    }

    @Test("The rejected buffer clears when the next session's own read fails, too")
    func theRejectedBufferClearsOnAFailedRead() async throws {
        let writeError = ReviewError.editConflicted(path: "a.txt")
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)

        var client = ReviewAdapter.editing(failure: writeError, reading: [fixture])
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("typed")))) { $0.diff.editor.updateBuffer("typed") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied) { $0.diff.editor.rejectCommit(with: writeError) }
        try #require(store.state.diff.editor.rejectedBuffer != nil)

        // Not the write's own refusal this time — the *next* session's read fails before a
        // session ever opens, and must not surface behind the previous rejection's Copy.
        client.read = { _, path in throw ReviewError.editRefused(path: path, reason: "disk read failed") }
        let secondStore = TestStore(initialState: store.state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        secondStore.exhaustivity = .off

        await secondStore.press(settling: .i)
        #expect(secondStore.state.diff.editor.rejectedBuffer == nil)
        #expect(secondStore.state.diff.editor.editFailure?.contains("disk read failed") == true)
    }

    @Test("A live update while editing leaves the session byte-identical")
    func anUpdateWhileInsertLeavesTheSessionUntouched() async throws {
        let before = [changed("a.txt"), changed("b.txt", "before")]
        let after = [changed("a.txt"), changed("b.txt", "after")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: before))
        state.setFocus(.diff)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        let session = try #require(state.diff.editor.session)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }
        store.exhaustivity = .off

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        // The other file went live — an open session does not suspend the live read (ADR-006) —
        // and the session itself did not move.
        #expect(store.state.files == after)
        #expect(store.state.diff.editor.session == session)
        #expect(store.state.focus == .insert)
    }

    @Test("An update that removes the edited hunk leaves the session pinned and editable")
    func anUpdateRemovingTheHunkLeavesTheSessionPinned() async throws {
        let after = [changed("a.txt", hunks: 1)]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.diff.highlight(1)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        let session = try #require(state.diff.editor.session)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }
        store.exhaustivity = .off

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        // The highlight stays on the session's hunk even though the diff lost it — the
        // editor renders from the session, and the commit resolves at the precondition.
        #expect(store.state.selectedFileID == "a.txt")
        #expect(store.state.diff.highlightedHunkID == 1)
        #expect(store.state.diff.editor.session == session)
    }

    @Test("An update that removes the whole file leaves the session pinned, and the commit still resolves")
    func anUpdateRemovingTheFileLeavesTheSessionPinned() async throws {
        let edits = LockIsolated<[FileEdit]>([])
        let afterCommit = [file("a.txt", changing: ["edited"]), changed("b.txt")]
        let rereads = LockIsolated([[changed("b.txt")], afterCommit])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file("a.txt", changing: ["changed 1"]), changed("b.txt")]))
        state.setFocus(.diff)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        let session = try #require(state.diff.editor.session)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(rereads: rereads, edits: edits)
        }
        store.exhaustivity = .off

        // The file vanishes from the *diff* — an external revert — while it still
        // exists on disk; the session must survive that.
        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: [changed("b.txt")])) }
        #expect(store.state.selectedFileID == "a.txt")
        #expect(store.state.diff.editor.session == session)

        await store.send(.diff(.editor(.bufferChanged("edited")))) { $0.diff.editor.updateBuffer("edited") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: afterCommit)) }

        // The captured range and precondition, untouched by everything the diff did.
        #expect(edits.value == [
            FileEdit(path: "a.txt", lines: 1..<2, replacement: ["edited"], expecting: ["changed 1"], hasTrailingNewline: true)
        ])
        #expect(store.state.focus == .diff)
    }

    // In the app's own mark store two identical hunks shared one stored digest, so an edit to one
    // of them had to be re-ranked onto the survivor (ADR-009). Identity questions dissolve when
    // git holds the record — each hunk's mark is index-vs-worktree equality over its own region —
    // so there is nothing left here to test above the seam. `IndexSpliceTests` is where the region
    // arithmetic that replaced it belongs.

    @Test("Undo applies the inverse through the seam, exactly one level deep", .tags(.undoEdit))
    func undoAppliesTheInverseOnce() async {
        let edits = LockIsolated<[FileEdit]>([])
        let original = [file("a.txt", changing: ["changed 1"])]
        let after = [file("a.txt", changing: ["edited"])]
        let rereads = LockIsolated([after, original])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: original))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(rereads: rereads, edits: edits, reading: original)
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("edited")))) { $0.diff.editor.updateBuffer("edited") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        await store.send(.undoRequested)
        await store.receive(\.diff.editor.undoRequested)
        await store.receive(\.diff.editor.undoApplied)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: original)) }

        // The inverse carries its own precondition: exactly what the commit wrote.
        #expect(edits.value == [
            FileEdit(path: "a.txt", lines: 1..<2, replacement: ["edited"], expecting: ["changed 1"], hasTrailingNewline: true),
            FileEdit(path: "a.txt", lines: 1..<2, replacement: ["changed 1"], expecting: ["edited"], hasTrailingNewline: true)
        ])
        #expect(store.state.diff.editor.pendingUndo == nil)

        // One level, no redo: a second request has nothing left to apply.
        await store.send(.undoRequested)
        await store.settle()
        #expect(edits.value.count == 2)
    }

    @Test("The next commit replaces the undo instead of stacking on it")
    func theNextCommitReplacesTheUndo() async {
        let edits = LockIsolated<[FileEdit]>([])
        let afterFirst = [file("a.txt", changing: ["edit one"])]
        let afterSecond = [file("a.txt", changing: ["edit two"])]
        let rereads = LockIsolated([afterFirst, afterSecond])
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(rereads: rereads, edits: edits, reading: [fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("edit one")))) { $0.diff.editor.updateBuffer("edit one") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: afterFirst)) }

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("edit two")))) { $0.diff.editor.updateBuffer("edit two") }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: afterSecond)) }

        #expect(store.state.diff.editor.pendingUndo == FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["edit one"],
            expecting: ["edit two"],
            hasTrailingNewline: true
        ))
    }

    @Test("A refused undo reports through the same surface and is not retried")
    func aRefusedUndoSurfacesTheError() async {
        let error = ReviewError.editConflicted(path: "a.txt")
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file("a.txt", changing: ["changed 1"])]))
        state.diff.editor.pendingUndo = FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["original"],
            expecting: ["changed 1"],
            hasTrailingNewline: true
        )
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(failure: error)
        }
        store.exhaustivity = .off

        await store.send(.undoRequested)
        await store.settle()

        #expect(store.state.diff.editor.editFailure == error.localizedDescription)
        // Nothing the reviewer typed was lost, so there is nothing to offer behind Copy.
        #expect(store.state.diff.editor.rejectedBuffer == nil)
        // The precondition failed, so newer content was protected — and stays protected.
        #expect(store.state.diff.editor.pendingUndo == nil)
    }

    @Test("Clicking a file row while editing commits the buffer first, then selects")
    func clickingARowWhileInsertCommitsFirst() async {
        let edits = LockIsolated<[FileEdit]>([])
        let after = [file("a.txt", changing: ["edited"]), changed("b.txt")]
        let rereads = LockIsolated([after])
        let files = [file("a.txt", changing: ["changed 1"]), changed("b.txt")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: files))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(rereads: rereads, edits: edits, reading: files)
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("edited")))) { $0.diff.editor.updateBuffer("edited") }
        // The pointer path must not drop the buffer silently: the click commits
        // exactly as `Esc` does, and only then follows the selection.
        await store.send(.fileTree(.fileSelected("b.txt")))
        await store.receive(\.diff.editor.editApplied)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        #expect(edits.value == [
            FileEdit(path: "a.txt", lines: 1..<2, replacement: ["edited"], expecting: ["changed 1"], hasTrailingNewline: true)
        ])
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.focus == .fileList)
        #expect(store.state.selectedFileID == "b.txt")
    }

    @Test("A refused commit from a click keeps its banner visible after the selection")
    func aRefusedCommitFromAClickKeepsItsBanner() async {
        let error = ReviewError.editConflicted(path: "a.txt")
        let files = [file("a.txt", changing: ["changed 1"]), changed("b.txt")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: files))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(failure: error, reading: files)
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.diff(.editor(.bufferChanged("what I typed")))) { $0.diff.editor.updateBuffer("what I typed") }
        await store.send(.fileTree(.fileSelected("b.txt")))
        // The refusal lands after the selection, so `select`'s banner clearing
        // cannot wipe it: the reviewer's text stays reachable behind Copy.
        await store.receive(\.diff.editor.editApplied)
        await store.settle()

        #expect(store.state.diff.editor.rejectedBuffer == "what I typed")
        #expect(store.state.diff.editor.editFailure == error.localizedDescription)
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.focus == .fileList)
        #expect(store.state.selectedFileID == "b.txt")
    }

    @Test("The context controls are inert while editing")
    func contextIsANoOpWhileInsert() async {
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        // The unimplemented client fails this test loudly if the subscription restarts.
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.settle()
        await store.send(.context(.widen))
        await store.settle()

        #expect(store.state.context == .default)
        #expect(store.state.diff.editor.session != nil)

        await store.press(.escape)
        await store.settle()
    }

    @Test("A discarding Esc after the diff lost the hunk leaves a valid highlight")
    func aDiscardClampsTheHighlight() async throws {
        let after = [changed("a.txt", hunks: 1)]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.diff.highlight(1)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }
        store.exhaustivity = .off

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }
        // Pinned by the session while it lives — the update took the hunk away.
        try #require(store.state.diff.highlightedHunkID == 1)

        // Nothing restarts the subscription when the session wrote nothing, so the pin has to
        // resolve right here — the discard answers for that as a no-op commit does.
        await store.press(.escape)
        await store.settle()

        #expect(store.state.diff.highlightedHunkID == 0)
        #expect(store.state.focus == .diff)
    }

    @Test("The editor follows its hunk's content when an update renumbers the hunks")
    func theSessionMatchesItsHunkByContent() throws {
        let before = file("a.txt", changing: ["one", "two"])
        let content = try stitchedContent(of: "a.txt", in: [before])
        let session = try #require(EditSession(file: before, hunk: before.hunks[1], todo: false, serial: 1, content: content))
        try #require(session.hunkID == 1)

        // The update reverted the first hunk: the survivor is renumbered to id 0,
        // so the session's captured id now names a hunk with someone else's content.
        let renumbered = file("a.txt", changing: ["two"], startingAt: 11)
        #expect(session.liveHunkID(in: renumbered) == 0)

        // Gone entirely — or another file: the editor renders from the session alone.
        #expect(session.liveHunkID(in: file("a.txt", changing: ["three"])) == nil)
        #expect(session.liveHunkID(in: file("b.txt", changing: ["two"])) == nil)
        #expect(session.liveHunkID(in: nil) == nil)

        // Twin hunks: the captured id wins while its content still matches.
        let twins = file("a.txt", changing: ["two", "two"])
        let twinContent = try stitchedContent(of: "a.txt", in: [twins])
        let twinSession = try #require(
            EditSession(file: twins, hunk: twins.hunks[1], todo: false, serial: 1, content: twinContent)
        )
        #expect(twinSession.liveHunkID(in: twins) == 1)
    }

    // swiftlint:disable:next todo
    // MARK: - Review TODO

    @Test("t opens a line above the first change with the comment token and the marker, cursor after it")
    func tOpensTheMarkerLineAboveTheFirstChange() async throws {
        let fixture = hunked(lines: [
            .context(0, old: 1, new: 1, "func demo() {"),
            .addition(1, new: 2, "    let value = 1"),
            .context(2, old: 2, new: 3, "}")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.settle()

        let session = try #require(store.state.diff.editor.session)
        #expect(session.buffer == "func demo() {\n    // TODO(review): \n    let value = 1\n}")
        #expect(session.markerLine == "    // TODO(review): ")
        #expect(session.markerLineIndex == 1)
        #expect(session.cursorLine == 1)
        // The precondition stays the untouched slice: the marker is buffer-only until Esc.
        #expect(session.originalLines == ["func demo() {", "    let value = 1", "}"])
        #expect(store.state.focus == .insert)
    }

    @Test("A pure deletion's marker takes its indentation from the line it is inserted above")
    func theMarkerIndentationComesFromTheLineItIsInsertedAbove() async throws {
        // The removed line is gone from the whole-file buffer now, so the marker's indentation
        // comes from whatever line sits at the boundary in its place (ADR-010).
        let fixture = hunked(lines: [
            .context(0, old: 1, new: 1, "begin"),
            .removal(1, old: 2, "removed()"),
            .context(2, old: 3, new: 2, "\tend")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.settle()

        let session = try #require(store.state.diff.editor.session)
        #expect(session.buffer == "begin\n\t// TODO(review): \n\tend")
        #expect(session.markerLineIndex == 1)
        #expect(session.cursorLine == 1)
    }

    @Test("A YAML hunk's marker is commented the way YAML comments", .tags(.reviewTodo))
    func theMarkerTokenFollowsTheFilesLanguage() async throws {
        let fixture = hunked(".github/workflows/pr.yml", lines: [
            .context(0, old: 1, new: 1, "jobs:"),
            .addition(1, new: 2, "    runs-on: macos-26"),
            .context(2, old: 2, new: 3, "steps:")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.settle()

        let session = try #require(store.state.diff.editor.session)
        #expect(session.buffer == "jobs:\n    # TODO(review): \n    runs-on: macos-26\nsteps:")
        #expect(session.markerLine == "    # TODO(review): ")
    }

    @Test("A marker with nothing typed after it is dropped by the save")
    func anEmptyInstructionIsDiscarded() async {
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        // The unimplemented `write` fails this test loudly if anything is written.
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.settle()
        await store.press(.return, .command)
        await store.settle()

        #expect(store.state.focus == .diff)
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.diff.editor.pendingUndo == nil)
    }

    @Test("A typed instruction is written into the file and the hunk returns to unmarked")
    func aTypedInstructionCommitsAndUnmarks() async throws {
        let edits = LockIsolated<[FileEdit]>([])
        let after = [hunked("a.txt", lines: [
            .removal(0, old: 1, "original"),
            .addition(1, new: 1, "// TODO(review): tighten this loop"),
            .addition(2, new: 2, "changed 1")
        ])]
        let rereads = LockIsolated([after])
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        state.markThroughSeam()
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(rereads: rereads, edits: edits, reading: [fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.settle()
        try #require(store.state.diff.editor.session?.buffer == "// TODO(review): \nchanged 1")

        let typed = "// TODO(review): tighten this loop\nchanged 1"
        await store.send(.diff(.editor(.bufferChanged(typed)))) { $0.diff.editor.updateBuffer(typed) }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        #expect(edits.value == [FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["// TODO(review): tighten this loop", "changed 1"],
            expecting: ["changed 1"],
            hasTrailingNewline: true
        )])
        // The inserted line coalesced into the hunk and reset its mark.
        #expect(store.state.diff.viewedHunkIDs.isEmpty)
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    @Test("Edits elsewhere in the buffer commit whole, a bare marker included")
    func editsElsewhereKeepTheBareMarker() async {
        let edits = LockIsolated<[FileEdit]>([])
        let after = [file("a.txt", changing: ["changed 1 EDITED"])]
        let rereads = LockIsolated([after])
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(rereads: rereads, edits: edits, reading: [fixture])
        }
        store.exhaustivity = .off

        await store.press(.t)
        await store.settle()

        // The marker stays bare, but another line was edited: dropping it would lose
        // that edit, so the whole buffer is written — pinned as chosen behaviour.
        let typed = "// TODO(review): \nchanged 1 EDITED"
        await store.send(.diff(.editor(.bufferChanged(typed)))) { $0.diff.editor.updateBuffer(typed) }
        await store.press(.return, .command)
        await store.receive(\.diff.editor.editApplied)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        #expect(edits.value == [FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["// TODO(review): ", "changed 1 EDITED"],
            expecting: ["changed 1"],
            hasTrailingNewline: true
        )])
    }

    // MARK: - The whole file, from a file row

    @Test("t in file-mode opens a marker above line 1, with the file's own lines still below it", .tags(.wholeFileNote))
    func tInFileModeOpensAtTheTopOfTheFile() async throws {
        // A hunk far down the file: the top of it is outside every hunk, which is the case the
        // hunk-derived session cannot express (ADR-010).
        let fixture = hunked("Sources/App.swift", newStart: 200, lines: [
            .context(0, old: 200, new: 200, "    let value = 1")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.fileList)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(settling: .t)

        let session = try #require(store.state.diff.editor.session)
        #expect(session.isFileAnchored)
        #expect(session.hunkID == nil)
        #expect(session.buffer.hasPrefix("// TODO(review): \n"))
        #expect(session.buffer.hasSuffix("let value = 1"))
        // The whole file now, not an empty precondition: the app reads content through the seam,
        // so this session can conflict like every other one (ADR-010).
        #expect(session.originalLines.count == 200)
        #expect(session.lines == 1..<201)
        #expect(session.markerLineIndex == 0)
        #expect(store.state.focus == .insert)
    }

    @Test("i in file-mode opens the whole file, with the caret at its very start", .tags(.wholeFileNote))
    func iInFileModeOpensAnEmptyBuffer() async throws {
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.fileList)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(settling: .i)

        let session = try #require(store.state.diff.editor.session)
        #expect(session.isFileAnchored)
        #expect(session.buffer == "changed 1")
        #expect(session.markerLine == nil)
        #expect(session.initialCaretOffset == 0)
    }

    @Test("The whole-file editor row is the first of the pane", .tags(.wholeFileNote))
    func theWholeFileEditorRendersAboveEveryHunk() async throws {
        let fixture = file("a.txt", changing: ["changed 1", "changed 2"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.fileList)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(settling: .t)

        // The card renders the session; the pane never holds a row for it (ADR-010).
        #expect(store.state.diff.editorCard?.serial == 1)
        // The hunks are all still there, underneath it.
        #expect(store.state.diff.hunkContents.isEmpty == false)
    }

    @Test("The typed note is written above line 1 and the review re-reads", .tags(.wholeFileNote))
    func theWholeFileNoteCommitsAtLineOne() async throws {
        let edits = LockIsolated<[FileEdit]>([])
        let fixture = file("a.txt", changing: ["changed 1"])
        let after = [file("a.txt", changing: ["changed 1"])]
        let rereads = LockIsolated([after])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.fileList)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .editing(rereads: rereads, edits: edits, reading: [fixture])
        }
        store.exhaustivity = .off

        await store.press(settling: .t)
        // The rest of the file's own line stays below the instruction — this is a whole-file
        // edit now, not an insertion (ADR-010).
        let typed = "// TODO(review): split this file\nchanged 1"
        await store.send(.diff(.editor(.bufferChanged(typed))))
        await store.press(settling: .return, .command)

        #expect(edits.value == [FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["// TODO(review): split this file", "changed 1"],
            expecting: ["changed 1"],
            hasTrailingNewline: true
        )])
        // Undo is the inverse: take the inserted line back out, and nothing else (ADR-010).
        #expect(store.state.diff.editor.pendingUndo == FileEdit(
            path: "a.txt",
            lines: 1..<3,
            replacement: ["changed 1"],
            expecting: ["// TODO(review): split this file", "changed 1"],
            hasTrailingNewline: true
        ))
        // Leaving lands on the diff, where the note is now a change of its own.
        #expect(store.state.focus == .diff)
    }

    @Test("An untouched whole-file buffer writes nothing", .tags(.wholeFileNote))
    func anUntouchedWholeFileBufferWritesNothing() async {
        let fixture = file("a.txt", changing: ["changed 1"])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.fileList)
        // The unimplemented `write` fails this test loudly if anything is written.
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading([fixture])
        }
        store.exhaustivity = .off

        await store.press(settling: .i)
        await store.press(settling: .return, .command)

        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.diff.editor.pendingUndo == nil)
    }

    @Test(
        "A file with nothing to type into refuses and says so",
        .tags(.wholeFileNote),
        arguments: [
            (
                ChangedFile(path: "gone.txt", change: .deleted, diff: .text([])),
                "it is deleted in the working tree."
            ),
            (
                ChangedFile(path: "icon.png", change: .modified, diff: .binary),
                "it holds no text this app can edit."
            ),
            (
                residueFile("staged.txt"),
                "it is staged content the working tree no longer has; mark it to clear it."
            )
        ]
    )
    func aFileWithNothingToTypeIntoRefuses(file: ChangedFile, reason: String) async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.fileList)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(settling: .t)

        // Refused before a session ever opened, so the reviewer stays where they were — and the
        // banner is why the press was not silent (ADR-007).
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.focus == .fileList)
        let banner = try #require(store.state.diff.editor.editFailureBanner)
        #expect(banner.detail == "\u{2018}\(file.path)\u{2019} cannot be edited here: \(reason)")
        #expect(banner.rejectedBuffer == nil)
    }

    @Test("Esc while the read is still in flight cancels it, and the late answer opens nothing")
    func escapeDuringTheOpenDoesNotReopenLater() async throws {
        let fixture = hunked(lines: [
            .context(0, old: 1, new: 1, "line 1"),
            .removal(1, old: 2, "old line"),
            .addition(2, new: 2, "new line"),
            .context(3, old: 3, new: 3, "line 3")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)

        let (answers, answer) = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.reading([fixture])
        let read = client.read
        client.read = { review, path in
            for await _ in answers {}
            return try await read(review, path)
        }

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.skipReceivedActions(strict: false)
        #expect(store.state.diff.editor.isOpeningSession)
        #expect(store.state.focus == .diff)

        // Nothing has appeared yet, so `Esc` cancels the request in place rather than
        // ascending a layer nothing opened over.
        await store.press(.escape)
        await store.skipReceivedActions(strict: false)
        #expect(store.state.diff.editor.isOpeningSession == false)
        #expect(store.state.focus == .diff, "focus after Esc was \(store.state.focus)")

        answer.finish()
        await store.skipReceivedActions(strict: false)

        #expect(store.state.focus == .diff, "focus after the late open landed was \(store.state.focus)")
        #expect(store.state.diff.editor.session == nil, "a session opened after the reviewer had left")
    }

    /// `DiffHunk.ID` is a positional `Int`, so file B's own hunk 0 answers to the same case as
    /// file A's — the read has to be checked against the path it was spent on, not trusted just
    /// because a hunk with that ID exists on whatever file is selected when it lands.
    @Test("A file picked while the read is in flight is not overwritten by the stale answer")
    func selectingAnotherFileDuringTheReadDoesNotOpenItsSession() async throws {
        let fileA = hunked("a.swift", lines: [
            .context(0, old: 1, new: 1, "a line 1"),
            .addition(1, new: 2, "a new line")
        ])
        let fileB = hunked("b.swift", lines: [
            .context(0, old: 1, new: 1, "b line 1"),
            .addition(1, new: 2, "b new line")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fileA, fileB]))
        state.selectFile("a.swift")
        state.setFocus(.diff)

        let (answers, answer) = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.reading([fileA, fileB])
        let read = client.read
        client.read = { review, path in
            for await _ in answers {}
            return try await read(review, path)
        }

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.skipReceivedActions(strict: false)
        #expect(store.state.diff.editor.isOpeningSession)

        // The click that bypasses `isOpeningSession`: it answers straight from the file tree,
        // not through the keymap's gate on the editor's own layer.
        await store.send(.fileTree(.fileSelected("b.swift")))
        await store.skipReceivedActions(strict: false)
        #expect(store.state.selectedFileID == "b.swift")

        answer.finish()
        await store.skipReceivedActions(strict: false)

        #expect(store.state.diff.editor.session == nil, "file A's stale read opened a session at all")
        #expect(store.state.diff.editor.isOpeningSession == false)
        #expect(store.state.selectedFileID == "b.swift", "the click must not be undone by the late answer")
    }

    @Test("A read that fails opens no session and says why on the banner")
    func aFailedReadOpensNoSessionAndBanners() async throws {
        let fixture = hunked(lines: [
            .context(0, old: 1, new: 1, "line 1"),
            .addition(1, new: 2, "new line")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)

        var client = ReviewAdapter()
        client.read = { _, path in throw ReviewError.editRefused(path: path, reason: "disk read failed") }

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(settling: .i)

        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.diff.editor.isOpeningSession == false)
        #expect(store.state.focus == .diff)
        let banner = try #require(store.state.diff.editor.editFailureBanner)
        #expect(banner.detail == "\u{2018}Sources/App.swift\u{2019} cannot be edited here: disk read failed")
    }

    @Test("A second i while the first read is still in flight starts no second read")
    func aSecondPressDuringTheReadIsSwallowed() async throws {
        let fixture = hunked(lines: [
            .context(0, old: 1, new: 1, "line 1"),
            .addition(1, new: 2, "new line")
        ])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [fixture]))
        state.setFocus(.diff)

        let (answers, answer) = AsyncStream<Void>.makeStream()
        let reads = LockIsolated(0)
        var client = ReviewAdapter.reading([fixture])
        let read = client.read
        client.read = { review, path in
            reads.withValue { $0 += 1 }
            for await _ in answers {}
            return try await read(review, path)
        }

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(.i)
        await store.skipReceivedActions(strict: false)
        #expect(store.state.diff.editor.isOpeningSession)

        await store.press(.i)
        await store.skipReceivedActions(strict: false)
        #expect(reads.value == 1, "a second i started a second read")

        answer.finish()
        await store.skipReceivedActions(strict: false)
        #expect(store.state.diff.editor.session != nil, "the one read in flight never opened a session")
    }
}
