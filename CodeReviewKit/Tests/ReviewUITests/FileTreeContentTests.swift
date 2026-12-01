import ComposableArchitecture
import Foundation
import Models
import Testing

@testable import ReviewUI

/// What the file pane is handed: one array of rows whose state is already resolved, so a view body
/// has nothing left to derive. Split out of `ReviewContentTests.swift` alongside the
/// six-feature split — `FileTreeFeature+Content.swift` is what resolves these rows now.
@Suite("File tree content")
@MainActor
struct FileTreeContentTests {
    /// Some states here are built directly rather than through `reviewing(_:)`, so the switch is
    /// written off here instead — `MarkAdvanceTests` is the suite that tests it.
    init() {
        resetMovesOnAfterMarking()
    }

    @Test("Every tree row reaches the file pane, in tree order")
    func fileRowsFollowTheTree() {
        let state = ReviewFeature.State.loaded(.nestedFolders)

        // Folders before files at every level, and a chain with one child collapsed into one row.
        // The trailing slash is what keeps a folder's id disjoint from a file's (see `FileTree`).
        #expect(state.fileTree.fileContents.map(\.id) == [
            "Sources/CodeReviewKit/",
            "Sources/CodeReviewKit/Features/Review/",
            "Sources/CodeReviewKit/Features/Review/ReviewFeature.swift",
            "Sources/CodeReviewKit/Models/",
            "Sources/CodeReviewKit/Models/FileTree.swift",
            "Tests/CodeReviewKitTests/",
            "Tests/CodeReviewKitTests/FileTreeTests.swift",
            "Package.swift"
        ])
    }

    @Test("A file row's id is the file's own, which is what the pane scrolls to")
    func fileRowIDsAreTheirPaths() {
        let state = ReviewFeature.State.loaded(.nestedFolders)

        // `FileTreeView` scrolls to `selectedFileID` among these row ids, so the two have to agree.
        for content in state.fileTree.fileContents {
            guard let file = content.fileContent else { continue }
            #expect(content.id == file.id)
        }
        #expect(state.fileTree.fileContents.compactMap(\.fileContent).map(\.id).contains(state.selectedFileID))
    }

    @Test("A folder row carries the collapsed chain's name and the depth the pane indents by")
    func folderRowsCarryTheirChain() {
        // The one fixture with folder chains that collapse into a single row.
        let state = ReviewFeature.State.loaded(.nestedFolders)

        #expect(state.fileTree.fileContents.compactMap(\.folderContent) == [
            FileContent.Folder(name: "Sources/CodeReviewKit", depth: 0),
            FileContent.Folder(name: "Features/Review", depth: 1),
            FileContent.Folder(name: "Models", depth: 1),
            FileContent.Folder(name: "Tests/CodeReviewKitTests", depth: 0)
        ])
        #expect(state.fileTree.fileContents.compactMap(\.fileContent).map(\.depth) == [2, 2, 1, 0])
    }

    @Test("A file row carries the change it stands for, where a rename came from, and its judgment")
    func fileRowsCarryTheirFile() async throws {
        // `movedFiles` is the fixture with a rename and a copy side by side, which is the pair a
        // row read from `sourcePath` alone could not tell apart.
        let store = TestStore.marking(.loaded(.movedFiles))
        let renamedPath = "Sources/CodeReviewKit/Clients/RepositoryClient.swift"
        let copiedPath = "Sources/CodeReviewKit/Clients/RepositoryClient+Demo.swift"

        await store.send(.fileTree(.fileSelected(renamedPath)))
        await store.receive(\.fileTree.delegate.selectionRequested) {
            $0.setFocus(.fileList)
            $0.selectFile(renamedPath)
        }
        await store.pressSpace()

        let renamed = try #require(store.state.fileTree.fileContents.first { $0.id == renamedPath }?.fileContent)
        #expect(renamed.id == renamedPath)
        #expect(renamed.name == "RepositoryClient.swift")
        #expect(renamed.change == .renamed(from: "Sources/CodeReviewKit/Clients/DiffProvider.swift"))
        // Read off the change itself, so the row cannot pair one file's letter with another's
        // source path.
        #expect(renamed.change.sourcePath == "Sources/CodeReviewKit/Clients/DiffProvider.swift")
        #expect(renamed.mark == .viewed)

        let copied = try #require(store.state.fileTree.fileContents.first { $0.id == copiedPath }?.fileContent)
        #expect(copied.change.sourcePath == "Sources/CodeReviewKit/Clients/RepositoryClient+LocalGit.swift")
        #expect(copied.mark == .unviewed)
    }

    @Test("The selected file's row is active in the pane with the keyboard and inactive in the other")
    func fileSelectionFollowsFocus() async {
        let store = TestStore(initialState: .loaded(.mixedChanges)) { ReviewFeature() }

        // Three rows: the `docs` folder, the file inside it that a review of this fixture opens
        // on, and `README.md`.
        #expect(store.state.fileTree.fileContents.map(\.selection) == [.unselected, .active, .unselected])

        await store.press(.l) { $0.setFocus(.diff) }

        // lazygit keeps the row where the reviewer will land visible, dimmed rather than dropped.
        #expect(store.state.fileTree.fileContents.map(\.selection) == [.unselected, .inactive, .unselected])
    }

    @Test("A mark on a hunk inside the file leaves the file's own row standing", .tags(.markPending))
    func aHunkMarkLeavesTheFileRowStanding() async throws {
        // Three hunks with the first already marked: the second's mark finds the file in progress
        // and leaves it in progress, so its row has nothing to say while the write is out.
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        state.setFocus(.diff)
        var store = TestStore.marking(state)
        await store.pressSpace()
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }

        func fileRow() throws -> FileContent.File {
            try #require(store.state.fileTree.fileContents.compactMap(\.fileContent).first)
        }
        try #expect(fileRow().mark == .partiallyViewed)

        // Held open for the reason the test below holds it: an instant answer clears
        // `marksInFlight` inside the fold-apply hop, before the row could ever be read waiting.
        let held = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.setViewed = { _, _, _ in for await _ in held.stream { break } }
        store = TestStore(initialState: store.state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.diff.markFoldApplied)
        try #expect(fileRow().mark == .partiallyViewed)

        held.continuation.finish()
        await store.finish()
        await store.skipReceivedActions()
        try #expect(fileRow().mark == .partiallyViewed)
    }

    @Test("Marking a file's last hunk folds it at once; the file's checkbox holds", .tags(.markPending))
    func theLastHunkFoldsBeforeTheFileFlips() async throws {
        // Two hunks, the first already marked, so this press is the one that completes the file —
        // the case where the store has real work to do and the row could jump ahead of it.
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        var store = TestStore.marking(state)
        await store.pressSpace()
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }

        func fileRow() throws -> FileContent.File {
            try #require(store.state.fileTree.fileContents.compactMap(\.fileContent).first)
        }
        func lastPart() -> HunkContent? {
            store.state.diff.hunkContents.last
        }
        try #expect(fileRow().mark == .partiallyViewed)

        // Held open, so the window genuinely outlives the press: an instant answer completes the
        // whole round trip inside the fold-apply hop and clears `marksInFlight` — a live
        // reference — before the row could ever be read mid-flight (the round trip runs through
        // `MarkingFeature` and `DiffFeature`, two hops further than it looks).
        let held = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.setViewed = { _, _, _ in for await _ in held.stream { break } }
        store = TestStore(initialState: store.state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.diff.markFoldApplied)

        // Folded on the press. The file's checkbox is the one that has to travel — this is the
        // mark that flips it on the host — so it holds the value it had rather than jumping to
        // viewed; the hunk it was pressed on is where the wait shows.
        #expect(lastPart()?.isFolded == true)
        #expect(lastPart()?.mark == .pending)
        try #expect(fileRow().mark == .partiallyViewed)

        held.continuation.finish()
        await store.finish()
        await store.skipReceivedActions()
        try #expect(fileRow().mark == .viewed)
    }

    @Test("A file row counts every comment on it, the ones the diff cannot mark included", .tags(.reviewComments))
    func fileRowsCountEveryComment() {
        var state = pullRequest(reviewing: [changed("a.txt"), changed("b.txt")])

        state.writeThreads([
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: []),
            // Neither of these has a row in the diff, and the tree is where a reviewer finds out that
            // the file has comments at all.
            ReviewThread(id: "T2", path: "a.txt", anchor: .line(1, side: .old), comments: []),
            ReviewThread(id: "T3", path: "a.txt", anchor: .file, comments: [])
        ])

        let counts = state.fileTree.fileContents.compactMap(\.fileContent).map { ($0.id, $0.commentCount) }
        #expect(counts.first { $0.0 == "a.txt" }?.1 == 3)
        #expect(counts.first { $0.0 == "b.txt" }?.1 == 0)
    }

    @Test("A file row carrying an unsent comment says so in its marker's colour", .tags(.draftMarkerColour))
    func fileRowsSayWhenSomethingIsUnsent() throws {
        var state = pullRequest(reviewing: [changed("a.txt"), changed("b.txt")])

        state.writeThreads([
            // Already on the pull request, with an unsent reply under it.
            ReviewThread(
                id: "T1",
                path: "a.txt",
                anchor: .line(1, side: .new),
                comments: [comment("c1"), comment("c2", isDraft: true)]
            ),
            ReviewThread(id: "T2", path: "b.txt", anchor: .file, comments: [comment("c3")])
        ])

        let rows = state.fileTree.fileContents.compactMap(\.fileContent)
        try #expect(#require(rows.first { $0.id == "a.txt" }).hasDraft)
        try #expect(#require(rows.first { $0.id == "b.txt" }).hasDraft == false)
    }

    @Test("A file row counts the open comments, and reads as resolved where every one is", .tags(.reviewComments))
    func fileRowsTellResolvedFromOpen() throws {
        var state = pullRequest(reviewing: [changed("a.txt"), changed("b.txt")])

        state.writeThreads([
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: [comment("c1")]),
            ReviewThread(id: "T2", path: "a.txt", anchor: .file, isResolved: true, comments: [comment("c2")]),
            // Settled by an autofix: resolved, and outdated because the fix moved the lines, which
            // leaves the host no line to name.
            ReviewThread(id: "T3", path: "b.txt", anchor: .file, isResolved: true, isOutdated: true, comments: [comment("c3")]),
            ReviewThread(id: "T4", path: "b.txt", anchor: .line(2, side: .new), isResolved: true, comments: [comment("c4")])
        ])

        let rows = state.fileTree.fileContents.compactMap(\.fileContent)
        let open = try #require(rows.first { $0.id == "a.txt" })
        #expect(open.commentCount == 1)
        #expect(open.commentsResolved == false)
        let settled = try #require(rows.first { $0.id == "b.txt" })
        #expect(settled.commentCount == 2)
        #expect(settled.commentsResolved)
    }

    private func comment(_ id: String, isDraft: Bool = false) -> ReviewThread.Comment {
        ReviewThread.Comment(
            id: id,
            author: "octocat",
            body: "a remark",
            createdAt: Date(timeIntervalSince1970: 1_760_000_000),
            isDraft: isDraft
        )
    }
}

private extension FileContent {
    /// `nil` on a file row, so an assertion can read the folder rows out of the pane's one list.
    var folderContent: Folder? {
        guard case let .folder(folder) = kind else { return nil }
        return folder
    }

    var fileContent: File? {
        guard case let .file(file) = kind else { return nil }
        return file
    }
}
