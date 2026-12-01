import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// What the diff pane is handed: one array of rows whose state is already resolved, so a view body
/// has nothing left to derive — ids, selection, the editing surface, a pending mark,
/// syntax runs and intraline emphasis. Split out of `ReviewContentTests.swift` alongside the
/// six-feature split; the title bands, the detail area and the pull request's chrome
/// stay there, `ReviewFeature`'s own content rather than `DiffFeature`'s.
@Suite("Diff content")
@MainActor
struct DiffContentTests {
    // MARK: - The diff pane's ids

    @Test("Every row across a multi-hunk file has a unique id, and names the hunk it belongs to")
    func rowIDsAreUniqueAcrossHunks() {
        var state = ReviewFeature.State(review: .demoRepository)
        // Each hunk numbers its lines from zero, so a nested loop would repeat ids and a
        // LazyVStack would drop the repeats — this is the regression that guards it.
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))

        let rows = state.diff.hunkContents
        let ids = rows.rowIDs

        #expect(rows.count == 3)
        #expect(ids.count == 9, "three parts, each a header and its two lines")
        #expect(Set(ids).count == ids.count)
        #expect(rows.map(\.hunkID) == [0, 1, 2])
    }

    @Test("A hunk's banner comes first, at the id the diff scrolls to")
    func bannerLeadsItsHunk() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        // One hunk of one line: the shortest file there is, so the id format the diff scrolls to
        // reads as a literal rather than as a count.
        state.apply(ChangeSet(files: [
            ChangedFile(
                path: "a.txt",
                change: .modified,
                diff: .text([
                    DiffHunk(
                        id: 0,
                        oldStart: 1,
                        oldCount: 1,
                        newStart: 1,
                        newCount: 1,
                        heading: "",
                        lines: [.context(0, old: 1, new: 1, "same")]
                    )
                ])
            )
        ]))

        // The one place the literal id format is pinned; every other suite names rows through
        // `rowID`, which builds the same string.
        #expect(state.diff.hunkContents.map(\.id) == ["a.txt-0"])
        #expect(state.diff.hunkContents.rowIDs == ["a.txt-0", "a.txt-0-l0"])
        #expect(state.diff.diffReveal == DiffReveal(rowID: "a.txt-0", placement: .topEdge))

        let part = try #require(state.diff.hunkContents.first)
        #expect(part.heading == nil)
        #expect(part.mark == .unviewed)
        #expect(part.isFolded == false)

        // git appends the enclosing declaration after the closing `@@`; an empty one becomes `nil`
        // so the view has an `if let` rather than an emptiness test.
        let described = ReviewFeature.State.loaded(.mixedChanges)
        #expect(described.diff.hunkContents.first?.heading == "## Vision & scope")
    }

    // MARK: - The hunk banner's line range

    @Test("A whole hunk's part carries git's own line range", .tags(.hunkBanner))
    func wholeHunkCarriesItsHeader() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))

        let hunk = try #require(state.diff.selectedFile?.hunks.first)
        let part = try #require(state.diff.hunkContents.first)
        #expect(part.lineRange == hunk.header)
    }

    @Test("Each run of a split hunk states its own line range, and no two runs share one", .tags(.hunkBanner))
    func splitPartsCarryTheirOwnRunsHeader() throws {
        var file = ChangedFile(path: "a.txt", change: .modified, diff: .text([
            hunk(id: 0, covering: 1...9, changing: [3, 6])
        ]))
        // Disagreement alone renders it split — no session pin yet (ADR-009).
        file.setViewed(true, ofRun: 0, inHunk: 0)
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        try #require(state.diff.isSplit(file.hunks[0], in: file))

        let runs = try #require(state.diff.selectedFile?.hunks.first?.changeRuns)
        let parts = state.diff.hunkContents
        #expect(parts.map(\.lineRange) == runs.map(\.header))
        #expect(Set(parts.map(\.lineRange)).count == parts.count,
                "a run == 0 mistake would collapse every range into the first")
    }

    @Test("The line layer's part carries the whole hunk's line range, not one run's own", .tags(.hunkBanner))
    func lineLayerPartCarriesTheWholeHunksHeader() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        state.diff.enterLineLayer()

        let hunk = try #require(state.diff.selectedFile?.hunks.first)
        let part = try #require(state.diff.hunkContents.first)
        #expect(part.lineRange == hunk.header)
    }

    // MARK: - What state the diff pane's rows are in

    @Test("Folding a hunk leaves every row where it was — the fold clips, it never removes")
    func aMarkedHunkFoldsToItsBanner() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        state.setFocus(.diff)
        let store = TestStore.marking(state)

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        let idsBeforeFold = store.state.diff.hunkContents.map(\.id)

        await store.pressSpace()
        let rows = store.state.diff.hunkContents

        // A fold inserts and removes nothing — the property that makes a ghost structurally
        // impossible: there is no `ForEach` removal for SwiftUI to keep painting.
        #expect(rows.map(\.id) == idsBeforeFold)

        // The fold is what the pane reports about the hunk, not something inferred from a row
        // count.
        let folded = try #require(rows.part(rowID("h1")))
        #expect(folded.mark == .viewed)
        #expect(folded.isFolded)
        #expect(folded.lines.count == 2, "the lines are carried, the fold only stops them being drawn")

        let neighbour = try #require(rows.first)
        #expect(neighbour.mark == .unviewed)
        #expect(neighbour.isFolded == false)
        #expect(rows.rowIDs == rowIDs(["h0", "h0l0", "h0l1", "h1", "h2", "h2l0", "h2l1"]),
                "the folded part draws its header and none of its lines")
    }

    @Test("A file re-opened to look again shows its lines back, still marked")
    func lookingAgainShowsTheLinesWithTheirMarks() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        let store = TestStore.marking(state)

        await store.pressSpace()
        let foldedRows = store.state.diff.hunkContents
        try #require(foldedRows.map(\.id) == rowIDs(["h0", "h1"]))
        let everyPartIsFolded = foldedRows.allSatisfy(\.isFolded)
        try #require(everyPartIsFolded)
        // The lines are carried either way — a fold decides whether they are drawn, not whether
        // the part holds them.
        try #require(foldedRows.allLines.count == 4)
        try #require(foldedRows.rowIDs == rowIDs(["h0", "h1"]))

        await store.press(.l) { $0.setFocus(.diff) }
        await store.press(.l)
        await store.receive(\.diff.descendRequested) { $0.diff.expandSelectedFile() }

        // One exception: the second read wants the lines, and a judged hunk's lines
        // step back rather than disappear — the only way a line is ever `isViewed`.
        let rows = store.state.diff.hunkContents
        #expect(rows.rowIDs == rowIDs(["h0", "h0l0", "h0l1", "h1", "h1l0", "h1l1"]))
        #expect(rows.allSatisfy { $0.isFolded == false })
        #expect(rows.map(\.mark) == [.viewed, .viewed])
        #expect(rows.allLines.map(\.isViewed) == [true, true, true, true])
    }

    @Test("A hunk's banner and its lines carry one selection state, dimmed in the pane without the keyboard")
    func hunkSelectionFollowsFocus() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }

        // Three rows per hunk: its banner and its two lines. "Is this row the selection, and does
        // its pane have the keyboard" is resolved once for the hunk, not per row.
        #expect(store.state.diff.hunkContents.map(\.selection) == [.unselected, .active, .unselected])
        #expect(store.state.diff.hunkContents.allLines.map(\.selection)
            == [.unselected, .unselected, .active, .active, .unselected, .unselected])
        #expect(store.state.diff.diffReveal == DiffReveal(rowID: rowID("h1"), placement: .topEdge))

        await store.press(.escape) { $0.setFocus(.fileList) }

        #expect(store.state.diff.hunkContents.map(\.selection) == [.unselected, .inactive, .unselected])
        #expect(store.state.diff.hunkContents.allLines.map(\.selection)
            == [.unselected, .unselected, .inactive, .inactive, .unselected, .unselected])
    }

    @Test("A binary file and an edit-less rename have no rows to lay out")
    func filesWithoutHunksHaveNoRows() {
        // The binary sorts first in this fixture's tree, so it is the file the review opens on.
        #expect(ReviewFeature.State.loaded(.addedDeletedAndBinary).diff.hunkContents.isEmpty)
        #expect(editlessRenameSelected().diff.hunkContents.isEmpty)
    }

    // MARK: - The editing surface

    @Test("The edited hunk keeps its own lines; the session is the card's, not the pane's")
    func aSessionLeavesItsHunksLinesAlone() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.enterInsert()

        // The card renders beside the pane, not inside it, so every part keeps its own lines.
        let rows = state.diff.hunkContents
        #expect(rows.rowIDs == rowIDs(["h0", "h0l0", "h0l1", "h1", "h1l0", "h1l1"]))

        #expect(try #require(state.diff.editorCard).buffer == state.diff.editor.session?.buffer)
    }

    @Test("Each session gets an editor row of its own, so no view is carried over into it")
    func eachSessionResolvesItsOwnEditorRow() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)

        state.enterInsert()
        let first = state.diff.editorCard?.serial
        state.diff.editor.commitBuffer()
        state.enterInsert()

        // The serial is what stops SwiftUI reusing one text view across sessions, and with it
        // the caret bug (ADR-010); `HunkEditorFocusProofUITests` pins the effect.
        #expect(first == 1)
        #expect(state.diff.editorCard?.serial == 2)
    }

    @Test("An i that opens nothing leaves the serial, and the editor row's id, where it was")
    func aRefusedSessionDoesNotMoveTheSerial() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1), file("gone.txt", changing: ["gone"], change: .deleted)]))
        state.setFocus(.diff)
        state.enterInsert()
        state.diff.editor.commitBuffer()

        // Editing a deleted file would re-create it, so `i` is refused — and a refusal must not
        // spend a serial, or the next real session would be handed the id of the view SwiftUI
        // has just torn down (ADR-010).
        state.selectFile("gone.txt")
        state.enterInsert()
        try #require(state.diff.editor.session == nil)

        state.selectFile("a.txt")
        state.enterInsert()
        #expect(state.diff.editorCard?.serial == 2)
    }

    @Test("i on a folded hunk resolves the editor under its banner, un-folded")
    func editingAFoldedHunkUnfoldsItStructurally() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.markThroughSeam()
        state.setFocus(.diff)
        try #require(state.diff.collapsedHunkIDs == [0, 1])
        state.enterInsert()

        // The editor stands where the folded hunk's rows would be, whatever the mark says;
        // the neighbour keeps its own folded lines, clipped rather than dropped.
        let rows = state.diff.hunkContents
        #expect(rows.rowIDs == rowIDs(["h0", "h0l0", "h0l1", "h1"]))

        let banner = try #require(rows.part(rowID("h0")))
        #expect(banner.mark == .viewed)
        #expect(banner.isFolded == false)
        #expect(try #require(rows.part(rowID("h1"))).isFolded)
    }

    @Test("A session whose hunk left the diff renders the editor alone, and no dead end")
    func anOrphanedSessionStillRendersItsEditor() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        state.enterInsert()
        let buffer = try #require(state.diff.editor.session?.buffer)

        // The update removed the last change; the session pins the surface (ADR-010).
        state.apply(ChangeSet(files: []))

        #expect(state.diff.hunkContents.isEmpty)
        #expect(state.diff.editorCard?.buffer == buffer)
        #expect(state.diff.diffPlaceholder == nil)
        #expect(state.hasNothingToReview == false)
        #expect(state.fileHeader == nil)
        #expect(state.diff.editor.editingTitle == "a.txt")
    }

    @Test("The editor follows its hunk by content when an update renumbers the survivors")
    func theEditorFollowsARenumberedHunk() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.diff.highlight(1)
        state.enterInsert()

        // The first hunk was reverted underneath the session: the survivor is renumbered
        // to id 0, and the editor must sit under *its* banner, not the stale id's.
        state.apply(ChangeSet(files: [file("a.txt", changing: ["changed 2"], startingAt: 11)]))

        let rows = state.diff.hunkContents
        #expect(rows.map(\.id) == [rowID("h0")])
        #expect(state.diff.editorCard?.serial == 1)
    }

    @Test("A refused commit resolves the banner the status surface renders")
    func aRefusedCommitResolvesItsBanner() {
        var state = ReviewFeature.State(review: .demoRepository)
        #expect(state.diff.editor.editFailureBanner == nil)

        state.diff.editor.editFailure = "content changed underneath"
        state.diff.editor.rejectedBuffer = "what the reviewer typed"

        #expect(state.diff.editor.editFailureBanner == EditFailureContent(
            detail: "content changed underneath",
            rejectedBuffer: "what the reviewer typed"
        ))
    }

    @Test("The card names the hunk it opened at, and a file row's card names none", .tags(.editSession))
    func editorCardNamesItsHunkOnlyWhenThereIsOne() throws {
        var hunkAnchored = ReviewFeature.State(review: .demoRepository)
        hunkAnchored.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        hunkAnchored.setFocus(.diff)
        hunkAnchored.enterInsert()
        #expect(try #require(hunkAnchored.diff.editorCard).hunkHeader != nil)

        var fileAnchored = ReviewFeature.State(review: .demoRepository)
        fileAnchored.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        fileAnchored.setFocus(.fileList)
        let file = try #require(fileAnchored.diff.selectedFile)
        let content = try stitchedContent(of: file.path, in: [file])
        fileAnchored.diff.editor.enterFileInsert(todo: false, content: content)
        #expect(try #require(fileAnchored.diff.editorCard).hunkHeader == nil)
    }

    @Test("An orphaned session's card drops its hunk header once the hunk has left the diff", .tags(.editSession))
    func editorCardDropsItsHunkHeaderWhenTheHunkIsGone() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 1)]))
        state.setFocus(.diff)
        state.enterInsert()
        #expect(try #require(state.diff.editorCard).hunkHeader != nil)

        state.apply(ChangeSet(files: []))
        #expect(try #require(state.diff.editorCard).hunkHeader == nil)
    }

    @Test("Under the card the edited hunk keeps its own lines, unlike the terminal host's editor row")
    func hunkContentsUnderTheCardKeepsTheHunksOwnLines() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.enterInsert()

        // The card renders beside the pane, not inside it, so every part keeps its own rows.
        let rows = state.diff.hunkContents
        #expect(rows.rowIDs == rowIDs(["h0", "h0l0", "h0l1", "h1", "h1l0", "h1l1"]))
    }

    // MARK: - What the diff pane shows when it has no rows

    @Test("The pane names the dead end it is at, and names none while it has rows")
    func diffPlaceholdersNameTheDeadEnd() {
        #expect(ReviewFeature.State.loaded(.mixedChanges).diff.diffPlaceholder == nil)
        // Nothing selected is a different dead end from a selected file with nothing to show.
        #expect(ReviewFeature.State.loaded(.clean).diff.diffPlaceholder == .noFileSelected)
        #expect(ReviewFeature.State.loaded(.addedDeletedAndBinary).diff.diffPlaceholder == .binaryFile)
        #expect(editlessRenameSelected().diff.diffPlaceholder == .noContentChanges)
        // A withheld patch is its own dead end: the file did change, which is not what a binary
        // says, and the reviewer has to be told the difference.
        #expect(withheldPatchSelected().diff.diffPlaceholder == .diffUnavailable)
    }

    // MARK: - Staging a line, seen from one ring out (ADR-009)

    @Test("A line staged in the layer reads in progress at once, before any re-read", .tags(.lineStaging))
    func aStagedLineReadsInProgressOptimistically() async throws {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        // The second hunk of the file the review opens on: its run holds more than one change
        // line, so one `Space` in the layer leaves a mid-run partial rather than a whole run.
        state.moveHighlight(by: 1)
        state.diff.enterLineLayer()
        // `enterLineLayer()` is `DiffFeature`'s own move now; the parent's mirror of it — what
        // develop's single flat method also did — is the caller's to keep in step.
        state.setFocus(.lines)
        let store = TestStore.marking(state)

        await store.pressSpace()

        // In the layer the banner already says it, and ascending is what the story is about: the
        // hunk the reviewer comes back to carries the progress they left in it.
        #expect(store.state.diff.hunkContents.last?.mark == .partiallyViewed)
        await store.send(.keyPressed(KeyInput(.escape))) {
            $0.diff.lineMode = nil
            $0.setFocus(.diff)
        }

        // The optimistic apply is what says this — no emission has been delivered — so the
        // in-progress state cannot be waiting on a subprocess round trip (ADR-009).
        #expect(store.state.diff.hunkContents.last?.mark == .partiallyViewed)
        #expect(store.state.fileTree.fileContents.compactMap(\.fileContent).first { $0.id == store.state.selectedFileID }?
            .mark == .partiallyViewed)
    }

    // MARK: - A mark that has not answered yet (ADR-009)

    @Test("While a mark is with the store its own checkbox says so, and claims no value", .tags(.markPending))
    func aMarkInFlightRendersAsPending() async {
        // Held open, so the pending window genuinely outlives the press: an endpoint that
        // answers at once races the fold-apply hop and lands before either checkbox could ever
        // be read as pending (the round trip runs through two more store hops than it looks).
        let held = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.setViewed = { _, _, _ in for await _ in held.stream { break } }
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .diff)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off
        let path = store.state.selectedFileID

        func fileRow() -> FileContent.File? {
            store.state.fileTree.fileContents.compactMap(\.fileContent).first { $0.id == path }
        }
        func part() -> HunkContent? {
            store.state.diff.hunkContents.first
        }

        #expect(part()?.mark != .pending)
        let standing = fileRow()?.mark

        // The press alone: the write has left, and no answer has come back. The optimistic fold
        // and the in-flight bookkeeping land synchronously, ahead of the seam's own answer —
        // `DiffFeature`'s fold state is reachable only through the production reducer, not
        // through an assert closure, so this is checked non-exhaustively.
        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.diff.markFoldApplied)

        // The hunk that was marked is waiting, and shows neither viewed nor unviewed while it is.
        // The file's row is not the one that was pressed: it keeps the value it had, so a mark
        // that leaves it where it stood moves nothing in the tree.
        #expect(part()?.mark == .pending, "pending is not viewed: nothing is claimed yet")
        #expect(fileRow()?.mark == standing)

        held.continuation.finish()
        await store.finish()
        await store.skipReceivedActions()

        // The answer is what ends it.
        #expect(part()?.mark == .viewed)
    }

    @Test("The fold lands on the press; only the checkbox waits for the store", .tags(.markPending))
    func theFoldDoesNotWaitForTheAnswer() async {
        // Held open for the same reason as the test above: only a genuine gap before the seam
        // answers lets the assertion below tell "folded" apart from "folded and already marked".
        let held = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.setViewed = { _, _, _ in for await _ in held.stream { break } }
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .diff)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        func part() -> HunkContent? { store.state.diff.hunkContents.first }
        #expect(part()?.isFolded == false)

        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.diff.markFoldApplied)

        // Folded already, and claiming nothing yet: the two halves of the press come apart
        // deliberately, so `Space` reads as one key over a store that answers slowly.
        #expect(part()?.isFolded == true)
        #expect(part()?.mark == .pending)

        held.continuation.finish()
        await store.finish()
        await store.skipReceivedActions()
        #expect(part()?.isFolded == true)
        #expect(part()?.mark == .viewed)
    }

    @Test("A refused mark springs the hunk back open", .tags(.markPending, .markFailure))
    func aRefusedMarkUnfolds() throws {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        let intent = try #require(state.markIntent(), "the fixture has a hunk to mark")
        let location = try #require(DiffFeature.foldLocation(of: intent.target))

        // The optimistic fold and its reversal are what the parent's `.markFoldApplied`/
        // `.markFoldReverted` cases call on `MarkingFeature`'s `.began`/`.refused` delegates
        // — called directly here since nothing in this test is asynchronous.
        state.diff.manualFolds(setting: location, to: intent.viewed)
        #expect(state.diff.hunkContents.first?.isFolded == true)

        state.diff.manualFolds(clearing: location)

        // The optimistic fold is not a second source of truth: refused, it goes back to being
        // derived from a mark that never changed.
        #expect(state.diff.hunkContents.first?.isFolded == false)
        #expect(state.diff.hunkContents.first?.mark == .unviewed)
    }

    // MARK: - Token runs

    @Test("A lexed file's lines carry runs and an unlexed file's carry none")
    func onlyLexedLanguagesAreTokenized() {
        var state = ReviewFeature.State.loaded(.swiftSource, focus: .diff)
        let swift = state.diff.hunkContents.allLines

        #expect(state.diff.selectedFile?.path == "Sources/CodeReviewKit/Models/Greeting.swift")
        #expect(swift.contains { !$0.tokens.isEmpty })

        // The same words, in a file no lexer claims: `let` and `0x1F` are prose there, and a run
        // over either would be the language gate leaking.
        var unlexed = reviewing([file("lib/client.rb", changing: ["let x = 0x1F"])])
        unlexed.setFocus(.diff)
        let lines = unlexed.diff.hunkContents.allLines
        let allPlain = lines.allSatisfy(\.tokens.isEmpty)
        #expect(lines.isEmpty == false)
        #expect(allPlain)
    }

    @Test("A run names a range inside the line it belongs to")
    func runsStayInsideTheirLine() {
        let state = ReviewFeature.State.loaded(.swiftSource, focus: .diff)

        for line in state.diff.hunkContents.allLines {
            let length = line.line.text.utf16.count
            for run in line.tokens {
                #expect(run.range.lowerBound >= 0 && run.range.upperBound <= length, "\(line.line.text)")
            }
            // Sorted and disjoint, which is what lets the theme walk them in a single pass.
            let pairs = zip(line.tokens, line.tokens.dropFirst())
            #expect(pairs.allSatisfy { $0.range.upperBound <= $1.range.lowerBound }, "\(line.line.text)")
        }
    }

    /// The two sides are lexed apart because they are two versions of the file, and
    /// this is the hunk where it shows: it opens inside `banner`'s multiline string, so its first
    /// lines are string on *both* sides — and the `"""` that closes it is the only evidence the
    /// pre-scan has that the hunk began there at all.
    @Test("A hunk that opens inside a multiline string colours as string, not as code")
    func aHunkOpeningMidStringIsSeeded() throws {
        let state = ReviewFeature.State.loaded(.swiftSource, focus: .diff)
        let lines = state.diff.hunkContents.filter { $0.hunkID == 1 }.allLines

        let removed = try #require(lines.first { $0.line.kind == .removal })
        let added = try #require(lines.first { $0.line.kind == .addition })
        #expect(removed.tokens.map(\.kind) == [.string])
        #expect(added.tokens.map(\.kind) == [.string])

        // Past the closing delimiter it is code again, which is the whole point of seeding.
        let check = try #require(lines.first { $0.line.text.contains("static func check") })
        #expect(check.tokens.contains { $0.kind == .keyword })
    }

    @Test("The insert buffer carries its own runs, and only where a lexer claims the file")
    func theEditorIsTokenizedToo() throws {
        var swift = ReviewFeature.State.loaded(.swiftSource, focus: .diff)
        swift.enterInsert(todo: false)
        let swiftEditor = try #require(swift.diff.editorCard)
        #expect(swiftEditor.tokens.isEmpty == false)

        var unlexed = reviewing([file("lib/client.rb", changing: ["let x = 0x1F"])])
        unlexed.setFocus(.diff)
        unlexed.enterInsert(todo: false)
        let unlexedEditor = try #require(unlexed.diff.editorCard)
        #expect(unlexedEditor.tokens.isEmpty)
    }

    @Test("A folded hunk's lines still colour, lexed once and memoised like any other")
    func aFoldedHunkIsLexedOnceAndMemoised() {
        var files = DemoRepository.swiftSource.changedFiles
        files[0].setViewed(true, ofHunk: 0)
        var state = ReviewFeature.State(review: .demoRepository)
        state.setFocus(.diff)
        state.apply(ChangeSet(files: files))

        // A folded part carries its lines even though it draws none of them, so they
        // still need a colour — a fully viewed file costs one lex per hunk on open, not none.
        let rows = state.diff.hunkContents.filter { $0.hunkID == 0 }
        #expect(rows.contains { $0.lines.isEmpty == false })
        let everyPartIsFolded = rows.allSatisfy(\.isFolded)
        #expect(everyPartIsFolded)

        let path = files[0].path
        // `NSCache` may already have evicted under a full run's memory pressure; resolving again
        // re-memoises, so only a repeated read proves the memo rather than a fluke of timing.
        func isMemoised(_ hunk: Int) -> Bool {
            var lexed = state.diff.hunkRuns.isMemoised(files[0].hunks[hunk], in: path)
            for _ in 0..<5 where !lexed {
                _ = state.diff.hunkContents
                lexed = state.diff.hunkRuns.isMemoised(files[0].hunks[hunk], in: path)
            }
            return lexed
        }
        #expect(isMemoised(0), "the folded hunk is")
        #expect(isMemoised(1), "the unfolded hunk is")
    }

    // MARK: - What changed inside a line

    /// The resolution layer's half of the feature: the ranges reach the pane as content, so no view
    /// body ever compares two lines.
    @Test("A changed line reaches the pane carrying the parts that differ", .tags(.intralineDiff))
    func aChangedLineCarriesItsDifference() throws {
        let state = ReviewFeature.State.loaded(.intralineChanges, focus: .diff)
        let lines = state.diff.hunkContents.filter { $0.hunkID == 0 }.allLines

        let removed = try #require(lines.first { $0.line.text.hasSuffix(".whitespaces)") })
        let added = try #require(lines.first { $0.line.text.hasSuffix(".newlines)") })
        #expect(removed.emphasis.map { String(Array(removed.line.text)[$0]) } == ["whitespaces"])
        #expect(added.emphasis.map { String(Array(added.line.text)[$0]) } == ["newlines"])

        // A context line has no counterpart and so nothing to point at.
        let unchanged = lines.filter { $0.line.kind == .context }.allSatisfy(\.emphasis.isEmpty)
        #expect(unchanged)
    }

    /// The reason the feature was asked for: two lines that read the same and are not.
    @Test("A change of whitespace alone is the only thing the row points at", .tags(.intralineDiff))
    func whitespaceAloneIsPointedAt() throws {
        let state = ReviewFeature.State.loaded(.intralineChanges, focus: .diff)
        let lines = state.diff.hunkContents.filter { $0.hunkID == 0 }.allLines

        let narrow = try #require(lines.first { $0.line.text == "  guard !trimmed.isEmpty else {" })
        let wide = try #require(lines.first { $0.line.text == "    guard !trimmed.isEmpty else {" })
        // Only the spaces that arrived: the two both sides share are not a difference.
        #expect(narrow.emphasis.isEmpty)
        #expect(wide.emphasis == [2..<4])

        // Trailing spaces, which have no other way of being seen at all.
        let trailing = try #require(lines.first { $0.line.text.hasSuffix("trimmed   ") })
        #expect(trailing.emphasis == [18..<21])
    }

    /// A mark is a claim that a counterpart exists. Where none does — the surplus side of an
    /// uneven run, a line replaced outright — the row keeps its end-to-end tint and no mark.
    @Test("A surplus removal and a rewritten line carry no marks at all", .tags(.intralineDiff))
    func aLineWithNoCounterpartIsLeftAlone() throws {
        let state = ReviewFeature.State.loaded(.intralineChanges, focus: .diff)
        let lines = state.diff.hunkContents.filter { $0.hunkID == 1 }.allLines

        let paired = try #require(lines.first { $0.line.text.contains("indent = 4") })
        #expect(paired.emphasis.isEmpty == false)

        let surplus = try #require(lines.first { $0.line.text.contains("width = 80") })
        #expect(surplus.emphasis.isEmpty)

        let rewritten = try #require(lines.first { $0.line.text.contains("func legacy") })
        #expect(rewritten.emphasis.isEmpty)
    }

    // MARK: - The comment markers (issue #58)

    @Test("Every rendered commented line carries a marker, and a draft says so in its own", .tags(.reviewComments))
    func markersLandOnTheRenderedLines() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        state.writeThreads([
            thread("published", on: 12),
            thread("mine", on: 12, isDraft: true),
            thread("elsewhere", on: 22)
        ])

        let lines = state.diff.hunkContents.allLines

        let commented = try #require(lines.first { $0.line.newNumber == 12 })
        #expect(commented.commentCount == 2)
        #expect(commented.hasDraft)
        let plain = try #require(lines.first { $0.line.newNumber == 22 })
        #expect(plain.commentCount == 1)
        #expect(plain.hasDraft == false)
        // Every other line says nothing at all: a marker on a line with no comment is a lie.
        #expect(lines.filter { $0.commentCount > 0 }.count == 2)
    }

    @Test("An unsent comment colours the line's marker and its hunk banner's", .tags(.draftMarkerColour))
    func aMixedThreadColoursTheLineAndTheBanner() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        // Already on the pull request, with an unsent reply under it: the marker's question is
        // whether there is work here that has not left, not whether the thread is a draft.
        state.writeThreads([mixedThread("answered", on: 12), thread("published", on: 22)])

        let rows = state.diff.hunkContents
        let commented = try #require(rows.allLines.first { $0.line.newNumber == 12 })
        #expect(commented.hasDraft)
        #expect(rows.map(\.hasDraft) == [true, false])
        let plain = try #require(rows.allLines.first { $0.line.newNumber == 22 })
        #expect(plain.hasDraft == false)
    }

    @Test("A thread the diff cannot draw a line for still colours its banner", .tags(.draftMarkerColour))
    func anUnsentRemarkOnARemovedLineColoursTheBanner() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        state.writeThreads([thread("removed side", on: 11, side: .old, isDraft: true)])

        let banner = try #require(state.diff.hunkContents.first)

        #expect(banner.commentCount == 1)
        #expect(banner.hasDraft)
    }

    @Test("A thread with no row of its own is counted on its hunk's banner and nowhere else")
    func threadsWithNoRowCountOnTheBanner() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        state.writeThreads([
            thread("removed side", on: 11, side: .old),
            thread("outdated", on: 12, isOutdated: true),
            thread("the file itself", on: nil)
        ])

        let rows = state.diff.hunkContents
        let banner = try #require(rows.first)

        // The removed-side thread and the outdated one are inside the first hunk; the file-level
        // one is inside no hunk at all (ADR-008).
        #expect(banner.commentCount == 2)
        #expect(rows.allLines.allSatisfy { $0.commentCount == 0 })
    }

    @Test("A marker over nothing but resolved threads reads as resolved", .tags(.reviewComments))
    func aResolvedThreadMarksItsLineAsResolved() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        state.writeThreads([
            thread("fixed", on: 12, isResolved: true),
            thread("open", on: 22),
            thread("fixed too", on: 22, isResolved: true)
        ])

        let lines = state.diff.hunkContents.allLines
        let settled = try #require(lines.first { $0.line.newNumber == 12 })
        #expect(settled.commentCount == 1)
        #expect(settled.commentsResolved)
        // An open thread beside a resolved one is still work: the marker counts what is open and
        // keeps the open look.
        let live = try #require(lines.first { $0.line.newNumber == 22 })
        #expect(live.commentCount == 1)
        #expect(live.commentsResolved == false)
    }

    @Test("A banner over only resolved threads reads as resolved", .tags(.reviewComments))
    func aBannerOverResolvedThreadsReadsAsResolved() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        // Resolved and outdated at once, as a thread the host's autofix settled arrives.
        state.writeThreads([
            thread("autofixed", on: 12, isResolved: true, isOutdated: true),
            thread("removed side", on: 11, side: .old, isResolved: true)
        ])

        let banner = try #require(state.diff.hunkContents.first)

        #expect(banner.commentCount == 2)
        #expect(banner.commentsResolved)
    }

    @Test("The popover hangs on the commented line, and on that thread's own banner otherwise")
    func theAnchorRowFollowsTheSelection() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        // The second thread hangs in the *other* hunk and on the removed side, so it has no row of
        // its own — while the highlight stays on the first hunk throughout.
        state.writeThreads([thread("published", on: 12), thread("removed side", on: 22, side: .old)])
        state.diff.toggleComments()

        // The anchor is a line's here, so it is the lines that carry the flag.
        let anchoredLine = state.diff.hunkContents.allLines.first(where: \.isCommentAnchor)
        let onALine = try #require(anchoredLine)
        #expect(onALine.line.newNumber == 12)
        // The reveal aims at the same row, so stepping the selection brings it on screen.
        #expect(state.diff.diffReveal?.rowID == onALine.id)

        state.diff.comments?.moveSelection(by: 1)
        // No line renders the thread, so the part's own header carries the anchor instead.
        let anchoredPart = state.diff.hunkContents.first(where: \.isCommentAnchor)
        let onTheBanner = try #require(anchoredPart)
        let anyLineIsAnchor = state.diff.hunkContents.allLines.contains(where: \.isCommentAnchor)
        #expect(anyLineIsAnchor == false)
        // Its own hunk's, not the highlighted hunk's: a popover pointing somewhere else claims the
        // remark is about the code it points at (ADR-008).
        #expect(onTheBanner.hunkID == 1)
        #expect(state.diff.highlightedHunkID == 0)

        // A thread inside no hunk at all has nowhere of its own, and falls back to the highlight.
        state.writeThreads([thread("the file itself", on: nil)])
        let onTheHighlight = state.diff.hunkContents.filter(\.isCommentAnchor)
        #expect(onTheHighlight.first?.hunkID == 0)

        // Nothing is anchored while the layer is closed.
        state.diff.toggleComments()
        #expect(state.diff.hunkContents.allSatisfy { !$0.isCommentAnchor })
    }

    @Test("A commented line's chip names its own thread, not the file's first")
    func theLineChipNamesItsOwnThread() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        state.writeThreads([thread("first", on: 12), thread("second", on: 22)])

        let lines = state.diff.hunkContents.allLines
        let twelve = try #require(lines.first { $0.line.newNumber == 12 })
        let twentyTwo = try #require(lines.first { $0.line.newNumber == 22 })
        #expect(twelve.commentThreadID == "first")
        #expect(twentyTwo.commentThreadID == "second")

        // The bug this pins: opened from the second line's chip the layer lands on *that* remark.
        // Routed through the file's first, the reviewer clicked one thread and was shown another.
        state.diff.openComments(selecting: twentyTwo.commentThreadID)
        #expect(state.diff.comments?.selection == "second")
    }

    @Test("A line carrying two threads names the one the layer opens on")
    func aLineWithTwoThreadsNamesTheLiveOne() throws {
        var state = pullRequest(reviewing: [commentedFile()])
        // The host's own order puts the settled remark first, and the layer's puts it last: a chip
        // routed through the array would land the reviewer on the one that is already answered.
        state.writeThreads([thread("settled", on: 12, isResolved: true), thread("live", on: 12)])

        let lines = state.diff.hunkContents.allLines
        let twelve = try #require(lines.first { $0.line.newNumber == 12 })
        #expect(twelve.commentThreadID == "live")

        state.diff.openComments(selecting: twelve.commentThreadID)
        // Which is also where `j` and `k` start from, so the chip and the walk agree.
        #expect(state.diff.comments?.selection == "live")
        #expect(state.diff.comments?.orderedThreads.first?.id == "live")
    }

    @Test("A line with no comments names no thread for a chip to open")
    func anUncommentedLineNamesNoThread() {
        var state = pullRequest(reviewing: [commentedFile()])
        state.writeThreads([thread("first", on: 12)])

        let lines = state.diff.hunkContents.allLines
        #expect(lines.allSatisfy { $0.line.newNumber == 12 || $0.commentThreadID == nil })
    }

    @Test("A working tree resolves no marker and no count at all")
    func aWorkingTreeCarriesNoComments() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [commentedFile()]))

        let rows = state.diff.hunkContents
        #expect(rows.allLines.allSatisfy { $0.commentCount == 0 && !$0.hasDraft })
        #expect(rows.allSatisfy { $0.commentCount == 0 && !$0.hasDraft })
    }
}

// MARK: - Comment fixtures

/// Two hunks ten lines apart, so a thread can hang inside one and not the other.
@MainActor
private func commentedFile() -> ChangedFile {
    ChangedFile(
        path: "a.txt",
        change: .modified,
        diff: .text([
            hunk(id: 0, covering: 10...14, changing: [12]),
            hunk(id: 1, covering: 20...24, changing: [22])
        ])
    )
}

private func thread(
    _ id: String,
    on line: Int?,
    side: ReviewThread.Side = .new,
    isResolved: Bool = false,
    isOutdated: Bool = false,
    isDraft: Bool = false
) -> ReviewThread {
    ReviewThread(
        id: id,
        path: "a.txt",
        anchor: line.map { .line($0, side: side) } ?? .file,
        isResolved: isResolved,
        isOutdated: isOutdated,
        comments: [
            ReviewThread.Comment(
                id: "\(id)-c",
                author: "octocat",
                body: "a remark",
                createdAt: Date(timeIntervalSince1970: 1_760_000_000),
                isDraft: isDraft
            )
        ]
    )
}

/// One published comment and an unsent reply under it — a mixed thread.
private func mixedThread(_ id: String, on line: Int) -> ReviewThread {
    ReviewThread(
        id: id,
        path: "a.txt",
        anchor: .line(line, side: .new),
        comments: [
            ReviewThread.Comment(
                id: "\(id)-published",
                author: "octocat",
                body: "a remark",
                createdAt: Date(timeIntervalSince1970: 1_760_000_000)
            ),
            ReviewThread.Comment(
                id: "\(id)-unsent",
                author: "me",
                body: "an answer",
                createdAt: Date(timeIntervalSince1970: 1_760_000_100),
                isDraft: true,
                isMine: true
            )
        ]
    )
}

// MARK: - Fixtures

/// A file the host listed without its patch — what a working tree never produces and a pull request
/// does, for a binary blob and an oversized diff alike.
private func withheldPatchSelected() -> ReviewFeature.State {
    var state = ReviewFeature.State(review: .demoRepository)
    state.apply(ChangeSet(files: [ChangedFile(path: "Sources/Huge.swift", change: .modified, diff: .unavailable)]))
    return state
}

/// `movedFiles` with its edit-less rename selected: git reports that file with no hunks at all, so
/// it is the one text diff the pane has nothing to lay out. Reached by selecting rather than by
/// hand-building, so the case stays the one the demo fixtures actually model.
private func editlessRenameSelected() -> ReviewFeature.State {
    var state = ReviewFeature.State.loaded(.movedFiles)
    state.selectFile("docs/decisions/0001-repository-client.md")
    return state
}

private extension FileContent {
    var fileContent: File? {
        guard case let .file(file) = kind else { return nil }
        return file
    }
}

/// The pane is handed one value per part now, so the assertions reach a header's fields on the
/// part itself and a line through the part that holds it.
extension [HunkContent] {
    var allLines: [HunkContent.Line] { flatMap(\.lines) }

    func part(_ id: String) -> HunkContent? { first { $0.id == id } }

    func line(_ id: String) -> HunkContent.Line? { allLines.first { $0.id == id } }
}
