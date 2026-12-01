import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// The tree pane: file motion in tree order, and how far through the review the reviewer is.
/// Split out of `ReviewFeatureTests.swift` alongside the six-feature split.
@Suite("File tree")
@MainActor
struct FileTreeFeatureTests {
    /// Some states here are built directly rather than through `reviewing(_:)`, so the switch is
    /// written off here instead — `MarkAdvanceTests` is the suite that tests it.
    init() {
        resetMovesOnAfterMarking()
    }

    // MARK: - Pane focus

    @Test("j and k walk the file list in tree order and the diff pane follows immediately")
    func walksFilesInTreeOrder() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.nestedFolders.changedFiles))
        let store = TestStore(initialState: state) { ReviewFeature() }

        // Tree order, not path order: folders come first, and folder rows are not files.
        #expect(store.state.fileTree.fileOrder == [
            "Sources/CodeReviewKit/Features/Review/ReviewFeature.swift",
            "Sources/CodeReviewKit/Models/FileTree.swift",
            "Tests/CodeReviewKitTests/FileTreeTests.swift",
            "Package.swift"
        ])

        await store.press(.j) {
            $0.selectFile("Sources/CodeReviewKit/Models/FileTree.swift")
        }
        #expect(store.state.diff.selectedFile?.path == "Sources/CodeReviewKit/Models/FileTree.swift")

        await store.press(.k) {
            $0.selectFile("Sources/CodeReviewKit/Features/Review/ReviewFeature.swift")
        }
    }

    @Test("The file selection stops at both ends of the tree rather than wrapping around")
    func fileMotionStopsAtTheEnds() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt"), changed("b.txt")]))
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.k)
        #expect(store.state.selectedFileID == "a.txt")

        await store.press(.j) { $0.selectFile("b.txt") }
        await store.press(.j)
        #expect(store.state.selectedFileID == "b.txt")
    }

    // MARK: - How far through the review you are

    @Test("The count is every changed file against the ones that are done")
    func theProgressCountsFiles() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2), binary("icon.png"), changed("b.txt", hunks: 1)]))
        let store = TestStore.marking(state)

        // A binary file counts in the total from the start; it enters the numerator only when its
        // index entry matches the worktree (ADR-009).
        #expect(store.state.files.count == 3)
        #expect(store.state.fileTree.viewedFileCount == 0)

        await store.pressSpace()
        try #require(store.state.fileTree.viewedFileCount == 1)

        // Tree order, which is path order at the root: `a.txt`, `b.txt`, `icon.png`.
        await store.press(.j) { $0.selectFile("b.txt") }
        await store.pressSpace()
        await store.press(.j) { $0.selectFile("icon.png") }
        await store.pressSpace()

        #expect(store.state.fileTree.viewedFileCount == 3)
    }

    @Test("A file that loses its changes leaves the count with nothing to say")
    func theProgressFollowsTheFileSet() async throws {
        let before = [changed("a.txt", hunks: 1), changed("b.txt", hunks: 1)]
        let viewed = {
            var file = changed("a.txt", hunks: 1)
            file.setViewed(true)
            return file
        }()
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: before))
        let store = TestStore.marking(state, .rereading(LockIsolated([[viewed, before[1]], []])))

        await store.pressSpace()
        // The mark's own re-read, which agrees with it, already settled inside `pressSpace()`.
        try #require(store.state.fileTree.viewedFileCount == 1)

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: [])) }

        // Nothing to review, so nothing renders — no "0/0". A review drained into a commit is
        // the intended workflow, not data loss.
        #expect(store.state.files.isEmpty)
        #expect(store.state.fileTree.viewedFileCount == 0)
    }

    // MARK: - The filter (issue #109)

    @Test("f drops the viewed files and a second f brings them back", .tags(.fileFilter))
    func theFilterDropsWhatIsViewed() async {
        let store = TestStore.marking(reviewing([changed("a.txt"), viewed("b.txt"), partlyViewed("c.txt")]))

        await store.press(.f) { $0.fileTree.toggleFilter() }
        #expect(store.state.fileTree.fileOrder == ["a.txt", "c.txt"])

        await store.press(.f) { $0.fileTree.toggleFilter() }
        #expect(store.state.fileTree.fileOrder == ["a.txt", "b.txt", "c.txt"])
    }

    @Test("The file under the cursor stays listed even when it is viewed", .tags(.fileFilter))
    func theCursorsFileIsNeverFilteredAway() async {
        var state = reviewing([viewed("a.txt"), changed("b.txt")])
        state.selectFile("a.txt")
        let store = TestStore.marking(state)

        await store.press(.f) { $0.fileTree.toggleFilter() }

        // The invariant `step(from:by:in:)` depends on: handed an id that is not in `fileOrder` it
        // answers `order.first`, and the selection would jump to the top of the tree.
        #expect(store.state.fileTree.fileOrder == ["a.txt", "b.txt"])
        #expect(store.state.selectedFileID == "a.txt")
    }

    @Test("f never moves the selection, in either direction", .tags(.fileFilter))
    func theFilterNeverMovesTheSelection() async {
        var state = reviewing([viewed("a.txt"), changed("b.txt"), changed("c.txt")])
        state.selectFile("b.txt")
        let store = TestStore.marking(state)

        await store.press(.f) { $0.fileTree.toggleFilter() }
        #expect(store.state.selectedFileID == "b.txt")

        await store.press(.f) { $0.fileTree.toggleFilter() }
        #expect(store.state.selectedFileID == "b.txt")
    }

    @Test("A completed file stays listed after the cursor leaves it, until another completes", .tags(.fileFilter))
    func theExemptionKeepsTheFileTheMarkCompleted() async {
        var state = reviewing([changed("a.txt"), changed("b.txt"), changed("c.txt")])
        state.fileTree.toggleFilter()
        let store = TestStore.marking(state)

        await store.pressSpace()
        await store.press(.j) { $0.selectFile("b.txt") }

        // Marked, the cursor moved off it, and still listed: the press that ticked it must not make
        // a row vanish from above the cursor.
        #expect(store.state.fileTree.viewedFileIDs == ["a.txt"])
        #expect(store.state.fileTree.fileOrder == ["a.txt", "b.txt", "c.txt"])
        #expect(store.state.selectedFileID == "b.txt")

        await store.pressSpace()
        await store.press(.j) { $0.selectFile("c.txt") }

        // At most one file is ever exempt: the exemption moves and the first drops out.
        #expect(store.state.fileTree.lastMarkedFileID == "b.txt")
        #expect(store.state.fileTree.fileOrder == ["b.txt", "c.txt"])
    }

    @Test("An unmark does not move the exemption", .tags(.fileFilter))
    func anUnmarkLeavesTheExemptionWhereItIs() async {
        var state = reviewing([changed("a.txt"), changed("b.txt")])
        state.fileTree.toggleFilter()
        let store = TestStore.marking(state)

        await store.pressSpace()
        await store.press(.j) { $0.selectFile("b.txt") }
        await store.pressSpace()
        // `b.txt` was not viewed, so this press marks it — the exemption moves to it.
        #expect(store.state.fileTree.lastMarkedFileID == "b.txt")

        await store.pressSpace()

        // The un-ticked file is unviewed, so the filter keeps it on its own.
        #expect(store.state.fileTree.lastMarkedFileID == "b.txt")
        #expect(store.state.fileTree.fileOrder == ["b.txt"])
    }

    @Test("f clears the exemption", .tags(.fileFilter))
    func theFilterClearsTheExemption() async {
        var state = reviewing([changed("a.txt"), changed("b.txt")])
        state.fileTree.toggleFilter()
        let store = TestStore.marking(state)

        await store.pressSpace()
        await store.press(.j) { $0.selectFile("b.txt") }
        #expect(store.state.fileTree.fileOrder == ["a.txt", "b.txt"])

        // Off and on again: entering the filtered list is always a fresh question.
        await store.press(.f) { $0.fileTree.toggleFilter() }
        await store.press(.f) { $0.fileTree.toggleFilter() }

        #expect(store.state.fileTree.lastMarkedFileID == nil)
        #expect(store.state.fileTree.fileOrder == ["b.txt"])
    }

    @Test("Everything viewed leaves the cursor's file alone in the list, and n/n in the band", .tags(.fileFilter))
    func everythingViewedIsOneRow() async throws {
        var state = reviewing([viewed("a.txt"), viewed("b.txt")])
        state.selectFile("b.txt")
        let store = TestStore.marking(state)

        await store.press(.f) { $0.fileTree.toggleFilter() }

        #expect(store.state.fileTree.fileContents.compactMap(\.listedFileID) == ["b.txt"])
        let progress = try #require(store.state.progress)
        // The band counts the whole change set, filtered or not — a filtered count would move the
        // bar when nothing was read.
        #expect(progress.viewed == 2)
        #expect(progress.total == 2)
    }

    @Test("j and k walk only the listed files, and the hunk roll-over follows them", .tags(.fileFilter))
    func motionWalksTheFilteredOrder() async {
        var state = reviewing([changed("a.txt", hunks: 2), viewed("b.txt"), changed("c.txt", hunks: 2)])
        state.fileTree.toggleFilter()
        let store = TestStore.marking(state)

        // `b.txt` is viewed, so it is not a row `j` can land on.
        await store.press(.j) { $0.selectFile("c.txt") }
        await store.press(.k) { $0.selectFile("a.txt") }

        // The roll-over past a file's last hunk walks `fileOrder` too, so it lands on the next file
        // that is still to read.
        store.exhaustivity = .off
        await store.press(settling: .l)
        await store.press(settling: .j)
        await store.press(settling: .j)
        #expect(store.state.selectedFileID == "c.txt")
    }

    @Test("A re-read that no longer carries the exempt file clears the exemption", .tags(.fileFilter))
    func aVanishedExemptFileClearsTheExemption() async {
        var state = reviewing([changed("a.txt"), changed("b.txt")])
        state.fileTree.toggleFilter()
        state.fileTree.noteMarkedViewed("a.txt")
        state.fileTree.rebuild()
        #expect(state.fileTree.lastMarkedFileID == "a.txt")
        let store = TestStore.marking(state)

        await store.send(.changedFilesResponse(.success(ChangeSet(files: [changed("b.txt")])))) {
            $0.apply(ChangeSet(files: [changed("b.txt")]))
        }

        // A path that comes back later must not silently inherit the exemption.
        #expect(store.state.fileTree.lastMarkedFileID == nil)
    }

    @Test("A re-read that drops the cursor's file leaves the survivors listed, never an empty pane", .tags(.fileFilter))
    func theFilteredPaneIsNeverEmpty() async {
        var state = reviewing([viewed("a.txt"), viewed("b.txt"), changed("c.txt")])
        state.selectFile("c.txt")
        state.fileTree.toggleFilter()
        #expect(state.fileTree.fileOrder == ["c.txt"])
        let store = TestStore.marking(state)

        let survivors = [viewed("a.txt"), viewed("b.txt")]
        await store.send(.changedFilesResponse(.success(ChangeSet(files: survivors)))) {
            $0.apply(ChangeSet(files: survivors))
        }

        // Every survivor is viewed, so the listing the filter derives is empty and the landing has
        // nothing to select. The fallback is transient: the next rebuild filters back to one row.
        #expect(store.state.selectedFileID == "a.txt")
        #expect(store.state.fileTree.fileContents.compactMap(\.listedFileID) == ["a.txt"])
    }

    // MARK: - The search (issue #183)

    @Test("The query narrows the list to files whose name contains it, case-insensitively", .tags(.fileSearch))
    func theSearchNarrowsByNameCaseInsensitively() async {
        let store = TestStore.marking(reviewing([changed("Apple.txt"), changed("banana.txt"), changed("Applesauce.txt")]))

        await store.send(.fileTree(.searchQueryChanged("APP"))) { $0.fileTree.setSearchQuery("APP") }

        #expect(Set(store.state.fileTree.fileOrder) == ["Apple.txt", "Applesauce.txt"])
    }

    @Test("A query matching a folder finds the files under it, not just a file's own name", .tags(.fileSearch))
    func theSearchMatchesTheWholePathNotOnlyTheFileName() async {
        var state = reviewing([changed("Sources/App.swift"), changed("Docs/App.md")])
        // Selected explicitly, so the cursor's own exemption cannot smuggle "Docs/App.md" back in.
        state.selectFile("Sources/App.swift")
        let store = TestStore.marking(state)

        await store.send(.fileTree(.searchQueryChanged("sources"))) { $0.fileTree.setSearchQuery("sources") }

        #expect(store.state.fileTree.fileOrder == ["Sources/App.swift"])
    }

    @Test("The file under the cursor stays listed even when the query does not match it", .tags(.fileSearch))
    func theCursorsFileSurvivesAQueryItDoesNotMatch() async {
        var state = reviewing([changed("a.txt"), changed("b.txt")])
        state.selectFile("b.txt")
        let store = TestStore.marking(state)

        await store.send(.fileTree(.searchQueryChanged("a"))) { $0.fileTree.setSearchQuery("a") }

        #expect(store.state.fileTree.fileOrder == ["a.txt", "b.txt"])
        #expect(store.state.selectedFileID == "b.txt")
    }

    @Test("A query and f compose; neither clears the other", .tags(.fileSearch))
    func theSearchComposesWithTheFilter() async {
        let store = TestStore.marking(
            reviewing([changed("apple.txt"), viewed("application.txt"), changed("banana.txt")])
        )

        await store.send(.fileTree(.searchQueryChanged("app"))) { $0.fileTree.setSearchQuery("app") }
        await store.press(.f) { $0.fileTree.toggleFilter() }
        // Matches "app" *and* is unviewed: "application.txt" is already viewed.
        #expect(store.state.fileTree.fileOrder == ["apple.txt"])

        await store.press(.f) { $0.fileTree.toggleFilter() }
        // The query alone again: both "app…" files, "banana.txt" still excluded.
        #expect(Set(store.state.fileTree.fileOrder) == ["apple.txt", "application.txt"])
    }

    @Test("A query matching nothing leaves only the cursor's row, not the whole change set", .tags(.fileSearch))
    func aQueryWithNoMatchesDoesNotFallBackToEverything() async {
        var state = reviewing([changed("a.txt"), changed("b.txt")])
        state.selectFile("a.txt")
        let store = TestStore.marking(state)

        await store.send(.fileTree(.searchQueryChanged("zzz"))) { $0.fileTree.setSearchQuery("zzz") }

        #expect(store.state.fileTree.fileOrder == ["a.txt"])
        #expect(store.state.fileTree.hasNoSearchMatches)
    }

    @Test("hasNoSearchMatches is false whenever the query is empty or something matches it", .tags(.fileSearch))
    func hasNoSearchMatchesTracksTheQuery() {
        var state = reviewing([changed("a.txt")])
        #expect(state.fileTree.hasNoSearchMatches == false)

        state.fileTree.setSearchQuery("zzz")
        #expect(state.fileTree.hasNoSearchMatches)

        state.fileTree.setSearchQuery("a")
        #expect(state.fileTree.hasNoSearchMatches == false)

        state.fileTree.setSearchQuery("")
        #expect(state.fileTree.hasNoSearchMatches == false)
    }

    @Test("startSearch is idempotent, and only Esc's clearing wipes the query", .tags(.fileSearch))
    func startSearchIsIdempotentAndEndSearchRespectsClearing() {
        var state = FileTreeFeature.State(
            files: [changed("a.txt")],
            selectedFileID: "a.txt",
            marksInFlight: Shared<Set<String>>(value: [])
        )
        state.rebuild()

        state.startSearch()
        #expect(state.isSearching)
        state.startSearch()
        #expect(state.isSearching)

        state.setSearchQuery("a")
        state.endSearch(clearing: false)
        #expect(state.isSearching == false)
        #expect(state.searchQuery == "a")

        state.startSearch()
        state.endSearch(clearing: true)
        #expect(state.isSearching == false)
        #expect(state.searchQuery.isEmpty)
    }

    @Test("searchFocusChanged(false) is a no-op unless the field still holds isSearching", .tags(.fileSearch))
    func searchFocusChangedGuardsItsOwnEcho() async {
        var state = FileTreeFeature.State(
            files: [changed("a.txt")],
            selectedFileID: "a.txt",
            marksInFlight: Shared<Set<String>>(value: [])
        )
        state.rebuild()
        let store = TestStore(initialState: state) { FileTreeFeature() }

        // The echo of the reducer's own Esc/↩: `isSearching` is already false, so this must
        // change nothing — never a second `endSearch`, never a rebuild (step 6's pitfall).
        await store.send(.searchFocusChanged(false))

        // A click on the field, from a standing start: it opens the search exactly as `/` does.
        await store.send(.searchFocusChanged(true)) { $0.startSearch() }
    }

    // MARK: - FileTreeFeature on its own

    /// A click resolves nothing by itself — `selectedFileID` is the parent's to write, so this
    /// feature can only ask for it.
    @Test("A click delegates the selection upward, landing on the file's first hunk")
    func clickDelegatesSelection() async {
        let files = [changed("a.txt"), changed("b.txt")]
        let selectedFileID: ChangedFile.ID? = "a.txt"
        let marksInFlight = Shared<Set<String>>(value: [])
        var state = FileTreeFeature.State(
            files: files,
            selectedFileID: selectedFileID,
            marksInFlight: marksInFlight
        )
        state.rebuild()
        let store = TestStore(initialState: state) { FileTreeFeature() }

        await store.send(.fileSelected("b.txt"))
        await store.receive(\.delegate.selectionRequested)
    }

    /// `rebuild()` is the whole of what replaces the old `didSet` on `files` — tree, order and the
    /// viewed/partial sets all derive from the array in one pass.
    @Test("rebuild derives the tree, the order and the viewed sets from the files array")
    func rebuildDerivesEveryCache() {
        var partial = changed("b.txt", hunks: 2)
        partial.setViewed(true, ofHunk: 0)
        var viewed = changed("c.txt")
        viewed.isViewed = true
        let files = [changed("a.txt"), partial, viewed]
        var state = FileTreeFeature.State(
            files: files,
            selectedFileID: nil,
            marksInFlight: Shared<Set<String>>(value: [])
        )

        state.rebuild()

        #expect(state.fileOrder == ["a.txt", "b.txt", "c.txt"])
        #expect(state.viewedFileIDs == ["c.txt"])
        #expect(state.partiallyViewedFileIDs == ["b.txt"])
    }
}

// MARK: - Filter fixtures

/// A file already viewed when the review opened — a mark that came through the seam (ADR-009).
func viewed(_ path: String) -> ChangedFile {
    var file = changed(path)
    file.isViewed = true
    return file
}

/// One hunk of two marked: in progress, so the filter keeps it.
func partlyViewed(_ path: String) -> ChangedFile {
    var file = changed(path, hunks: 2)
    file.setViewed(true, ofHunk: 0)
    return file
}
