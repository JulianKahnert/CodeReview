import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import Models
import ReviewAdapterDemo
import ReviewAdapterGitHub
import ReviewAdapterLocal
import Testing

@testable import ReviewUI

/// `ReviewFeature`'s own orchestration: loading and re-subscribing, pane focus, context size, the
/// pull request's incremental range, and copying a path out of the diff band. Editing, the verdict
/// overlay and marking moved to `EditorFeatureTests`, `SubmitReviewFeatureTests` and
/// `MarkingFeatureTests`/`DiffFeatureTests` alongside the six-feature split; the
/// fixtures at the bottom of this file stay here, reachable module-wide.
@Suite("Review feature")
@MainActor
struct ReviewFeatureTests {
    /// Written false before every test: a raw `ReviewFeature.State(review:)` construction reads
    /// it directly, and an exhaustive `TestStore` comparison does not reliably see a later
    /// override — `MarkAdvanceTests` is the suite that tests the switch itself.
    init() {
        resetMovesOnAfterMarking()
    }

    @Test("Opening a repository loads its changed files and selects the first one")
    func loadsAndSelectsFirstFile() async {
        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
        }

        await store.send(.onTask) {
            $0.isLoading = true
        }
        await store.receive(\.changedFilesResponse.success) {
            $0.isLoading = false
            $0.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        // Folders come first in the tree, so the file inside `docs/` is what the
        // reviewer's eye lands on — not `README.md`, which sorts first by path.
        #expect(store.state.selectedFileID == "docs/user-stories.md")
        #expect(store.state.files.map(\.path) == ["README.md", "docs/user-stories.md"])
    }

    @Test("The first selection follows the tree, not the flat list of paths")
    func selectsFirstFileInTreeOrder() async {
        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.nestedFolders)
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.success) {
            $0.isLoading = false
            $0.apply(ChangeSet(files: DemoRepository.nestedFolders.changedFiles))
        }

        // Sorted by path, `Package.swift` comes first; in the tree, folders come first,
        // so the reviewer's eye lands on the file inside `Sources` instead.
        #expect(store.state.files.first?.path == "Package.swift")
        #expect(store.state.selectedFileID == "Sources/CodeReviewKit/Features/Review/ReviewFeature.swift")
    }

    @Test("A clean working tree loads to an empty review with nothing selected")
    func cleanWorkingTree() async {
        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.clean)
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.success) {
            $0.isLoading = false
            $0.apply(ChangeSet(files: []))
        }

        #expect(store.state.selectedFileID == nil)
        #expect(store.state.fileTree.rows.isEmpty)
        #expect(store.state.hasLoaded)
    }

    @Test("A failure is reported instead of showing an empty review")
    func reportsFailure() async {
        let error = ReviewError.notARepository(path: "/demo")
        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.failure) {
            $0.isLoading = false
            $0.loadFailure = error.localizedDescription
        }

        #expect(store.state.files.isEmpty)
        // Nothing ever loaded, so this one may render as a bare error.
        #expect(store.state.hasLoaded == false)
    }

    @Test("Selecting a file switches the diff pane to it")
    func selectsAFile() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        let store = TestStore(initialState: state) { ReviewFeature() }

        #expect(store.state.selectedFileID == "docs/user-stories.md")

        // The click only names the file; the selection is the parent's write, one hop later.
        await store.send(.fileTree(.fileSelected("README.md")))
        await store.receive(\.fileTree.delegate.selectionRequested) {
            $0.selectFile("README.md")
        }

        #expect(store.state.diff.selectedFile?.path == "README.md")
    }

    @Test("A repeated subscription keeps the selected file and does not flash the loading state")
    func resubscribingKeepsSelection() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        state.selectFile("docs/user-stories.md")

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
        }

        // `isLoading` stays false because content is already on screen.
        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success)

        #expect(store.state.selectedFileID == "docs/user-stories.md")
    }

    // MARK: - Live updates

    @Test("An update replaces the whole changed-file set, not only the selected file")
    func updateReplacesEveryFile() async {
        let before = [changed("README.md", "before"), changed("docs/notes.md", "before")]
        let after = [changed("README.md", "after"), changed("docs/notes.md", "after")]
        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(before), .success(after)])
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.success) {
            $0.isLoading = false
            $0.apply(ChangeSet(files: before))
        }
        await store.receive(\.changedFilesResponse.success) {
            $0.apply(ChangeSet(files: after))
        }

        // `README.md` is the file nobody is looking at, and it is current too.
        #expect(store.state.files == after)
        #expect(store.state.selectedFileID == "docs/notes.md")
    }

    @Test("A file that starts having changes gains its row, collapsed folder chain and all")
    func updateGrowsTheTree() async {
        let before = [changed("README.md")]
        let after = [changed("README.md"), changed("docs/api/reference.md")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: before))

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        #expect(store.state.fileTree.rows.map(\.name) == ["docs/api", "reference.md", "README.md"])
    }

    @Test("The selected file survives an update that leaves it in place")
    func selectionSurvivesAnUpdate() async {
        let before = [changed("a.txt"), changed("b.txt", "before")]
        let after = [changed("a.txt"), changed("b.txt", "after")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: before))
        state.selectFile("b.txt")

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        #expect(store.state.selectedFileID == "b.txt")
        #expect(store.state.diff.selectedFile == after[1])
    }

    @Test("A selected file that loses its changes hands the selection to the file below it")
    func selectionFallsToTheFileBelow() async {
        let before = [changed("a.txt"), changed("b.txt"), changed("c.txt")]
        let after = [changed("a.txt"), changed("c.txt")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: before))
        state.selectFile("b.txt")

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        // The neighbour, not `a.txt` — the first row in the tree.
        #expect(store.state.selectedFileID == "c.txt")
    }

    @Test("A selected last file that loses its changes hands the selection to the file above it")
    func selectionFallsToTheFileAbove() async {
        let before = [changed("a.txt"), changed("b.txt"), changed("c.txt")]
        let after = [changed("a.txt"), changed("b.txt")]
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: before))
        state.selectFile("c.txt")

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.success(after)])
        }

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: after)) }

        #expect(store.state.selectedFileID == "b.txt")
    }

    @Test("A failed update keeps the review that is already on screen")
    func failedUpdateKeepsTheReview() async {
        let error = ReviewError.commandFailed(command: "git diff", status: 128, message: "index.lock exists")
        let files = DemoRepository.mixedChanges.changedFiles
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: files))

        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
        }

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.failure) {
            $0.loadFailure = error.localizedDescription
        }

        #expect(store.state.files == files)
        #expect(store.state.selectedFileID == "docs/user-stories.md")
        // Loaded content is what decides between a banner and a bare error page.
        #expect(store.state.hasLoaded)
        #expect(store.state.isLoading == false)
    }

    @Test("A pull request whose credential is refused asks for another one, once", .tags(.tokenReplacement))
    func aRefusedCredentialIsReportedOnce() async {
        let error = ReviewError.unauthorized(host: "github.com")
        let store = TestStore(initialState: ReviewFeature.State(review: .demoPullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error), .failure(error)])
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.failure) {
            $0.isLoading = false
            $0.loadFailure = error.localizedDescription
            $0.hasReportedRefusedCredential = true
        }
        await store.receive(\.delegate.credentialRefused, .demoPullRequest)
        // The next poll refuses again a quarter of a minute later. The banner stands and nothing
        // is delegated: a prompt the reviewer cancelled must stay cancelled.
        await store.receive(\.changedFilesResponse.failure)
    }

    @Test("A working tree's failure asks for no credential", .tags(.tokenReplacement))
    func aWorkingTreeNeverAsksForACredential() async {
        let error = ReviewError.unauthorized(host: "github.com")
        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
        }

        // A local review reads no host and needs no token, so there is nothing to replace —
        // exhaustivity is what proves no delegate followed.
        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.failure) {
            $0.isLoading = false
            $0.loadFailure = error.localizedDescription
        }
    }

    @Test("A failure that is not a refusal asks for no credential", .tags(.tokenReplacement))
    func anUnreachableHostAsksForNoCredential() async {
        let error = ReviewError.network(reason: "The Internet connection appears to be offline.")
        let store = TestStore(initialState: ReviewFeature.State(review: .demoPullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
        }

        // The token is fine; the network is not. Raising the credential prompt here would ask the
        // reviewer to fix the wrong thing.
        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.failure) {
            $0.isLoading = false
            $0.loadFailure = error.localizedDescription
        }
    }

    @Test("A token that starts failing after a read that worked asks again", .tags(.tokenReplacement))
    func aRefusalAfterASuccessAsksAgain() async {
        let error = ReviewError.unauthorized(host: "github.com")
        let files = [changed("a.txt")]
        let store = TestStore(initialState: ReviewFeature.State(review: .demoPullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error), .success(files), .failure(error)])
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.failure) {
            $0.isLoading = false
            $0.loadFailure = error.localizedDescription
            $0.hasReportedRefusedCredential = true
        }
        await store.receive(\.delegate.credentialRefused, .demoPullRequest)
        await store.receive(\.changedFilesResponse.success) {
            $0.loadFailure = nil
            $0.hasReportedRefusedCredential = false
            $0.apply(ChangeSet(files: files))
        }
        // A revocation between two reads is a new refusal, not the one already answered.
        await store.receive(\.changedFilesResponse.failure) {
            $0.loadFailure = error.localizedDescription
            $0.hasReportedRefusedCredential = true
        }
        await store.receive(\.delegate.credentialRefused, .demoPullRequest)
    }

    @Test("A repository that becomes readable again resumes without being reopened")
    func recoversAfterAFailure() async {
        let error = ReviewError.notARepository(path: "/demo")
        let files = [changed("a.txt")]
        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error), .success(files)])
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.failure) {
            $0.isLoading = false
            $0.loadFailure = error.localizedDescription
        }
        await store.receive(\.changedFilesResponse.success) {
            $0.loadFailure = nil
            $0.apply(ChangeSet(files: files))
        }

        #expect(store.state.files == files)
        #expect(store.state.loadFailure == nil)
    }

    @Test("What the file list itself has to admit lands beside the files, and leaves with them")
    func aListLevelNoticeLandsAndClears() async {
        let truncated = ChangeSet(files: [changed("a.txt")], notice: .truncated(shown: 1, total: 700))
        let whole = ChangeSet(files: [changed("a.txt"), changed("b.txt")])
        let asked = LockIsolated([DiffRange]())
        var client = ReviewAdapter()
        client.changes = { _, _, range in
            asked.withValue { $0.append(range) }
            return AsyncStream { continuation in
                continuation.yield(.success(truncated))
                continuation.yield(.success(whole))
                continuation.finish()
            }
        }

        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.success) {
            $0.isLoading = false
            $0.apply(truncated)
        }
        #expect(store.state.notice == .truncated(shown: 1, total: 700))

        // The notice belongs to the answer that carried it: the complete list that follows has to
        // take it off the screen, or the review would go on claiming files are missing.
        await store.receive(\.changedFilesResponse.success) { $0.apply(whole) }
        #expect(store.state.notice == nil)
        // Nothing toggles the axis yet, so every read asks for the whole change.
        #expect(asked.value == [.all])
    }

    // MARK: - The toolbar's spinner, over a re-read the reviewer asked for (issue #116)

    @Test("⌘R raises the spinner and a successful answer clears it", .tags(.reviewDecisionInToolbar))
    func refreshRequestedRaisesTheSpinner() async {
        let store = TestStore(initialState: ReviewFeature.State.loaded(.pullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.pullRequest)
        }

        await store.send(.refreshRequested) { $0.isAskingAgain = true }
        // Nothing changed on the host, so the re-read changes no state beyond clearing the flag.
        await store.receive(\.changedFilesResponse.success) { $0.isAskingAgain = false }
    }

    @Test("A refused re-read clears the spinner too, leaving the last known content on screen",
          .tags(.reviewDecisionInToolbar))
    func aRefusedReReadClearsTheSpinner() async {
        let error = ReviewError.commandFailed(command: "git diff", status: 128, message: "refused")
        let store = TestStore(initialState: ReviewFeature.State.loaded(.pullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
        }

        await store.send(.refreshRequested) { $0.isAskingAgain = true }
        await store.receive(\.changedFilesResponse.failure) {
            $0.isAskingAgain = false
            $0.loadFailure = error.localizedDescription
        }
    }

    @Test("Submitting a verdict raises the spinner through the re-read it triggers",
          .tags(.reviewDecisionInToolbar))
    func submittingAVerdictRaisesTheSpinner() async {
        var state = ReviewFeature.State.loaded(.pullRequest)
        state.submit = SubmitReviewFeature.State(review: state.review)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.pullRequest)
        }

        await store.send(.submit(.delegate(.reReadRequested))) { $0.isAskingAgain = true }
        await store.receive(\.changedFilesResponse.success) { $0.isAskingAgain = false }
    }

    @Test("An answer the poll delivers on its own leaves the spinner down", .tags(.reviewDecisionInToolbar))
    func thePollLeavesTheSpinnerDown() async {
        let store = TestStore(initialState: ReviewFeature.State(review: .demoPullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.pullRequest, .pullRequest)
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.success) {
            $0.isLoading = false
            $0.apply(ChangeSet(
                files: DemoRepository.pullRequest.changedFiles,
                threads: DemoRepository.pullRequest.reviewThreads,
                pullRequest: DemoRepository.pullRequest.facts
            ))
        }
        #expect(store.state.isAskingAgain == false)

        // The subscription's second element — the fifteen-second poll, in production — with
        // nothing asked for it.
        await store.receive(\.changedFilesResponse.success)
        #expect(store.state.isAskingAgain == false)
    }

    // MARK: - The two funnels reach every child

    /// What `@SharedReader` used to give for free and a pushed copy cannot: a seventh child, or
    /// one forgotten line in `writeFiles`, desyncs the tree from the diff with no diagnostic.
    @Test("Every child holds the diff the parent wrote, down to the two nested inside the diff")
    func writingTheDiffReachesEveryChild() throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2), changed("b.txt", hunks: 2)]))
        state.setFocus(.diff)
        state.diff.enterLineLayer()
        state.enterInsert()
        try #require(state.diff.lineMode != nil)
        try #require(state.diff.editor.session != nil)

        let updated = [changed("a.txt", hunks: 2, text: "rewritten"), changed("b.txt", hunks: 2)]
        state.writeFiles(updated)

        #expect(state.files == updated)
        #expect(state.fileTree.files == updated)
        #expect(state.diff.files == updated)
        #expect(state.marking.files == updated)
        #expect(state.diff.editor.files == updated)
        #expect(state.diff.lineMode?.files == updated)
        // The tree's caches derive from the same write, so they cannot lag it either.
        #expect(state.fileTree.fileOrder == updated.map(\.id))
    }

    @Test("Every child holds the file the parent selected")
    func selectingAFileReachesEveryChild() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2), changed("b.txt", hunks: 2)]))

        state.selectFile("b.txt")

        #expect(state.selectedFileID == "b.txt")
        #expect(state.fileTree.selectedFileID == "b.txt")
        #expect(state.diff.selectedFileID == "b.txt")
        #expect(state.diff.editor.selectedFileID == "b.txt")
        // The line layer is a place *in* a file, so a selection closes it rather than carrying
        // it across — which is why it has no copy to check here.
        #expect(state.diff.lineMode == nil)
    }

    @Test("Every child that renders a comment holds the threads the parent wrote", .tags(.reviewComments))
    func writingThreadsReachesEveryChild() throws {
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 2), changed("b.txt", hunks: 2)])
        state.diff.toggleComments()
        try #require(state.diff.comments != nil)

        let threads = [
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: []),
            ReviewThread(id: "T2", path: "b.txt", anchor: .file, comments: [])
        ]
        state.writeThreads(threads)

        #expect(state.threads == threads)
        #expect(state.diff.threads == threads)
        // The tree counts rather than keeping them: a fifty-file tree must not walk every thread
        // fifty times per layout pass.
        #expect(state.fileTree.commentCounts == [
            "a.txt": CommentTally(open: 1),
            "b.txt": CommentTally(open: 1)
        ])
        // The open layer sees its own file's, which is the copy the popover reads.
        #expect(state.diff.comments?.threads.map(\.id) == ["T1"])
    }

    @Test("An update that leaves a file with no comments closes the layer over it")
    func anEmptiedFileClosesTheLayer() throws {
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 2)])
        state.writeThreads([ReviewThread(id: "T1", path: "a.txt", anchor: .file, comments: [])])
        state.diff.toggleComments()
        try #require(state.diff.comments != nil)

        state.writeThreads([])

        #expect(state.diff.comments == nil)
    }

    @Test("A thread read that failed does not run the funnel at all", .tags(.reviewComments))
    func aFailedThreadReadWritesNothing() throws {
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 2)])
        let threads = [ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: [])]
        state.writeThreads(threads)

        state.apply(ChangeSet(
            files: [changed("a.txt", hunks: 2)],
            notice: .commentsUnavailable,
            threads: nil
        ))

        // Every child keeps what the last successful read gave it — the markers and the counts
        // included, because the comments did not go away.
        #expect(state.threads == threads)
        #expect(state.diff.threads == threads)
        #expect(state.fileTree.commentCounts == ["a.txt": CommentTally(open: 1)])
        #expect(state.notice == .commentsUnavailable)
    }

    // MARK: - Pane focus

    @Test("A review opens with the file list focused and the first hunk already highlighted")
    func opensOnTheFileList() {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        let store = TestStore(initialState: state) { ReviewFeature() }

        #expect(store.state.focus == .fileList)
        #expect(store.state.diff.highlightedHunkID == 0)
    }

    @Test("Enter and l move focus to the diff, on the selected file's first hunk")
    func descendsIntoTheDiff() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.l) { $0.setFocus(.diff) }
        #expect(store.state.diff.highlightedHunkID == 0)

        await store.press(.escape) { $0.setFocus(.fileList) }
        // `l` is the same motion as `Enter` — the point of naming motions, not keys.
        await store.press(.l) { $0.setFocus(.diff) }
    }

    @Test("Esc and h return focus to the file list with the file selection preserved")
    func ascendsToTheFileList() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.escape) { $0.setFocus(.fileList) }
        #expect(store.state.selectedFileID == "docs/user-stories.md")
        #expect(store.state.diff.highlightedHunkID == 0)
    }

    @Test("A motion reaches the focused pane only")
    func motionsDoNotCrossPanes() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2), changed("b.txt", hunks: 2)]))
        let store = TestStore(initialState: state) { ReviewFeature() }

        // In the file list, `j` moves the file and leaves the highlight alone.
        await store.press(.j) { $0.selectFile("b.txt") }
        #expect(store.state.diff.highlightedHunkID == 0)

        // In the diff, `j` moves the hunk and leaves the file alone.
        await store.press(.l) { $0.setFocus(.diff) }
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        #expect(store.state.selectedFileID == "b.txt")
    }

    @Test("Clicking a file focuses the file list, so j keeps meaning what the click meant")
    func clickingAFileFocusesTheFileList() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.fileTree(.fileSelected("README.md")))
        await store.settle()

        #expect(store.state.focus == .fileList)
        #expect(store.state.selectedFileID == "README.md")
    }

    // MARK: - Hunk highlight and hunk motion

    // MARK: - Flow across file boundaries

    // MARK: - Context size

    @Test("Widening re-reads at the wider context and keeps the reviewer on their change", .tags(.contextExpand))
    func wideningKeepsTheHighlightedChange() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: merging(at: .default)))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .answering(merging(at:))
        }

        // The second hunk: the change on line 20.
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }

        // The gap between the two changes merges at five lines of context — one line at a
        // time, so two presses from the default of three.
        await store.send(.context(.widen)) { $0.stepContext(.widen) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: merging(at: .lines(4)))) }
        await store.send(.context(.widen)) { $0.stepContext(.widen) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: merging(at: .lines(5)))) }

        #expect(store.state.context == .lines(5))
        // Merging the first two hunks moved the id, even though the change the reviewer
        // was reading did not.
        #expect(store.state.diff.highlightedHunkID == 0)
        let highlighted = try #require(store.state.diff.selectedHunks.first { $0.id == store.state.diff.highlightedHunkID })
        #expect(highlighted.lines.contains { $0.text == "line 20 changed" })
    }

    @Test("A hunk that widening merged away does not send the reviewer to the top of the file")
    func wideningDoesNotResetToTheFirstHunk() async {
        var state = ReviewFeature.State(review: .demoRepository, context: .lines(4))
        state.apply(ChangeSet(files: merging(at: .lines(4))))
        state.setFocus(.diff)
        state.diff.highlight(2)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .answering(merging(at:))
        }

        await store.send(.context(.widen)) { $0.stepContext(.widen) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: merging(at: .lines(5)))) }

        // Three hunks became two, so id 2 is gone. Falling back to the first hunk — what
        // an id-only rule does — would drop the reviewer 50 lines above their change.
        #expect(store.state.diff.highlightedHunkID == 1)
    }

    @Test("Narrowing splits the merged hunk again and lands on the change that was read")
    func narrowingKeepsTheHighlightedChange() async {
        var state = ReviewFeature.State(review: .demoRepository, context: .lines(5))
        state.apply(ChangeSet(files: merging(at: .lines(5))))
        state.setFocus(.diff)
        state.diff.highlight(1)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .answering(merging(at:))
        }

        await store.send(.context(.narrow)) { $0.stepContext(.narrow) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: merging(at: .lines(4)))) }

        #expect(store.state.context == .lines(4))
        #expect(store.state.diff.highlightedHunkID == 2)
    }

    @Test("Narrowing stops at one line of context, and full is a direct jump")
    func contextClampsAndJumps() async {
        let files: @Sendable (DiffContext) -> [ChangedFile] = { [changed("a.txt", "at \($0.lines)")] }
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: files(.default)))
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .answering(files)
        }

        // Narrowing from the default (3) reaches the one-line floor in two presses.
        await store.send(.context(.narrow)) { $0.stepContext(.narrow) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files(.lines(2)))) }
        await store.send(.context(.narrow)) { $0.stepContext(.narrow) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files(.lines(1)))) }

        // Already at the floor, so there is nothing to ask the seam for.
        await store.send(.context(.narrow))
        #expect(store.state.context == .lines(1))

        // The dedicated jump goes straight to `.full`, not through the ladder.
        await store.send(.context(.full)) { $0.stepContext(.full) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files(.full))) }
        #expect(store.state.context == .full)

        // Already showing the whole file, so widening further is a no-op.
        await store.send(.context(.widen))
        #expect(store.state.context == .full)

        // `.full` persists as the line count git is asked for, so it round-trips as `.full`.
        #expect(store.state.storedContextLines == DiffContext.full.lines)
    }

    @Test("The whole-file button is a toggle: asked again it lands on the three-line default", .tags(.contextExpand))
    func theWholeFileAskTogglesBack() async {
        let files: @Sendable (DiffContext) -> [ChangedFile] = { [changed("a.txt", "at \($0.lines)")] }
        var state = ReviewFeature.State(review: .demoRepository, context: .full)
        state.apply(ChangeSet(files: files(.full)))
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .answering(files)
        }

        await store.send(.context(.full)) { $0.stepContext(.full) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files(.default))) }

        #expect(store.state.context == .default)
    }

    @Test("The chosen size is kept for the next review, and nothing is kept until one is chosen")
    func theChosenSizeIsRemembered() async {
        let files: @Sendable (DiffContext) -> [ChangedFile] = { [changed("a.txt", "at \($0.lines)")] }
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: files(.default)))
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .answering(files)
        }

        #expect(store.state.storedContextLines == nil)

        await store.send(.context(.widen)) { $0.stepContext(.widen) }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files(.lines(4)))) }

        #expect(store.state.storedContextLines == 4)
    }

    // MARK: - Marking a hunk

    @Test("Space asks the seam for the hunk under the cursor, and only for that one")
    func spaceAsksTheSeamForTheHighlightedHunk() async throws {
        let marks = LockIsolated<[(path: String, hunk: DiffHunk.ID?, viewed: Bool)]>([])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 3)]))
        state.setFocus(.diff)
        state.diff.highlight(2)
        // `.quiet` because a landed mark restarts the read, which this case is not about.
        var client = ReviewAdapter.quiet
        client.setViewed = { repository, target, viewed in
            let hunk: DiffHunk.ID? = if case let .hunk(_, hunk) = target { hunk.id } else { nil }
            #expect(repository == .demoRepository)
            marks.withValue { $0.append((target.path, hunk, viewed)) }
        }
        let store = TestStore(initialState: state) { ReviewFeature() } withDependencies: {
            $0.reviewAdapter = client
        }

        await store.pressSpace()

        // Nothing above the seam touches the index, so what the review asked for *is* the write
        // (ADR-005).
        let recorded = try #require(marks.value.first)
        #expect(marks.value.count == 1)
        #expect(recorded.path == "a.txt")
        #expect(recorded.hunk == 2)
        #expect(recorded.viewed)
    }

    // `MarkingFeatureTests.aMarkIsIdentifiedByItsTarget`/`aSecondRequestOnAMarkInFlightIsSwallowed`
    // now cover this directly against `MarkingFeature`'s own store.

    // MARK: - Marking a file, and files completing themselves

    // MARK: - A viewed file collapses itself

    // MARK: - Whatever is already staged opens as viewed

    // What used to live here — fingerprint reconciliation, the identical-twin cases,
    // the rename migration and the marks file round trip — has no mechanism left to test. The
    // richer replacements are repository-level: `WorkingTreeIndexTests` covers the derivation
    // itself against real `git add -p` states.

    // MARK: - How far through the review you are

    // MARK: - The range a pull request is read at (ADR-005)

    @Test(
        "r asks the seam the other question, and asking it again asks the first one back",
        .tags(.incrementalRange)
    )
    func theRangeToggleRestartsTheSubscription() async {
        let asked = LockIsolated<[DiffRange]>([])
        let files = [file("a.txt", changing: ["changed 1"])]
        let store = TestStore(initialState: pullRequest(reviewing: files)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .ranging(asked, answering: files)
        }

        await store.send(.onTask)
        // The same files as the state already holds, so the first answer changes nothing on
        // screen — this case is about the question, not the answer.
        await store.receive(\.changedFilesResponse.success)
        await store.press(.r) { $0.toggleRange() }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files)) }
        await store.press(.r) { $0.toggleRange() }
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files)) }

        // Each press is a new question for the seam rather than something done to the diff on
        // screen, so the range rides along on every read (ADR-005).
        #expect(asked.value == [.all, .sinceLastReview, .all])
        #expect(store.state.range == .all)
    }

    @Test("r over a working tree changes nothing and asks nothing")
    func theRangeToggleIsInertOverAWorkingTree() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file("a.txt", changing: ["changed 1"])]))
        state.setFocus(.diff)
        // The unimplemented client fails this test loudly if the subscription restarts.
        let store = TestStore(initialState: state) { ReviewFeature() }

        // Exhaustive and without a closure: "changes nothing" is the whole assertion.
        await store.press(.r)

        #expect(store.state.range == .all)
    }

    @Test("A notice about the answer lands beside it, and the next answer without one takes it off")
    func aNoticeArrivesWithTheAnswerAndClearsWithIt() async {
        let files = [file("a.txt", changing: ["changed 1"])]
        let truncated = ChangeSet(files: files, notice: .truncated(shown: 1, total: 12))
        let store = TestStore(initialState: ReviewFeature.State(review: .demoPullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .admitting([truncated, ChangeSet(files: files)])
        }
        store.exhaustivity = .off

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.success) {
            $0.isLoading = false
            $0.apply(truncated)
        }
        #expect(store.state.notice == .truncated(shown: 1, total: 12))

        // Replaced rather than merged: the notice describes the answer that just arrived, so an
        // answer without one has to take the last one off the screen.
        await store.receive(\.changedFilesResponse.success) { $0.apply(ChangeSet(files: files)) }
        #expect(store.state.notice == nil)
    }

    // MARK: - Copying the path out of the diff band

    @Test("Clicking the path confirms it for a moment, and the confirmation takes itself down")
    func copyingThePathConfirmsAndExpires() async {
        let clock = TestClock()
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off

        await store.send(.pathCopied("docs/user-stories.md")) {
            $0.copiedPath = "docs/user-stories.md"
        }
        // The band reads it as resolved content, never from the field.
        #expect(store.state.fileHeader?.isPathCopied == true)

        await clock.advance(by: .seconds(1.5))
        await store.receive(\.copyConfirmationFaded) { $0.copiedPath = nil }
        #expect(store.state.fileHeader?.isPathCopied == false)
    }

    @Test("A second click supersedes the first, so the older timer cannot cut it short")
    func secondCopyRestartsTheConfirmation() async {
        let clock = TestClock()
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off

        await store.send(.pathCopied("README.md")) { $0.copiedPath = "README.md" }
        await clock.advance(by: .seconds(1))
        await store.send(.pathCopied("docs/user-stories.md")) {
            $0.copiedPath = "docs/user-stories.md"
        }

        // Where the first click's timer would have fired: cancelled with the click it
        // belonged to, or it would take the second confirmation down half a second early.
        await clock.advance(by: .seconds(1))
        await clock.advance(by: .seconds(0.5))
        await store.receive(\.copyConfirmationFaded) { $0.copiedPath = nil }
    }

    @Test("A copy while editing is not silenced: it takes nothing away from the session")
    func copyingThePathWhileEditing() async {
        let clock = TestClock()
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.continuousClock = clock
        }
        store.exhaustivity = .off

        await store.send(.pathCopied("docs/user-stories.md")) {
            $0.copiedPath = "docs/user-stories.md"
        }
        #expect(store.state.isEditing)

        await clock.advance(by: .seconds(1.5))
        await store.receive(\.copyConfirmationFaded) { $0.copiedPath = nil }
    }

    @Test("Clicking the path only copies it, and opens nothing, in either mode", .tags(.openInEditor))
    func clickingThePathOnlyCopies() async throws {
        let opened = LockIsolated<[URL]>([])

        let workingTreeClock = TestClock()
        let workingTree = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.continuousClock = workingTreeClock
            $0.externalEditor.open = { file, _, _ in opened.withValue { $0.append(file) } }
        }
        workingTree.exhaustivity = .off
        await workingTree.send(.pathCopied("docs/user-stories.md")) {
            $0.copiedPath = "docs/user-stories.md"
        }
        await workingTreeClock.advance(by: .seconds(1.5))
        await workingTree.receive(\.copyConfirmationFaded)

        let pullRequestClock = TestClock()
        let pullRequest = TestStore(initialState: .loaded(.pullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.continuousClock = pullRequestClock
            $0.externalEditor.open = { file, _, _ in opened.withValue { $0.append(file) } }
        }
        pullRequest.exhaustivity = .off
        let path = try #require(pullRequest.state.fileHeader?.path)
        await pullRequest.send(.pathCopied(path)) { $0.copiedPath = path }
        await pullRequestClock.advance(by: .seconds(1.5))
        await pullRequest.receive(\.copyConfirmationFaded)

        // Neither click reaches an editor — `o` owns the open now, over a working tree and over a
        // pull request alike, and the click keeps only the copy.
        opened.withValue { #expect($0.isEmpty) }
    }

    // MARK: - Opening what you are reading

    @Test("o opens the file in Xcode, at the line you are reading", .tags(.openInEditor))
    func oOpensTheFileInXcode() async throws {
        registerDemoRepositoriesForTesting()
        // The line is recorded beside the file rather than read back off the state: asserting
        // `editorLine` against the rule that computes it is that rule spelled twice, and passes
        // however wrong the line handed over is.
        let opened = LockIsolated<[(file: URL, line: Int?, project: URL)]>([])
        let store = TestStore(initialState: .loaded(.mixedChanges)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .libGit2
            $0.externalEditor.open = { file, line, project in
                opened.withValue { $0.append((file, line, project)) }
            }
        }
        store.exhaustivity = .off
        let anchor = try #require(
            store.state.diff.selectedHunks.first { $0.id == store.state.diff.highlightedHunkID }?.anchorLine
        )
        let path = try #require(store.state.fileHeader?.path)

        await store.press(settling: .o)

        opened.withValue {
            // The editor gets the file itself, which is the band's own path resolved against the
            // repository, and the line the reviewer is standing on rather than the top of the file.
            #expect($0.count == 1)
            #expect($0.first?.file == DemoRepository.mixedChanges.url.appending(path: path))
            #expect($0.first?.line == anchor)
            // The project named is the repository root itself, exactly as `xed -p` would be given.
            #expect($0.first?.project == DemoRepository.mixedChanges.url)
        }
    }

    @Test("Over an empty review o does nothing: there is no file for the band to name")
    func oIsInertOverAnEmptyReview() async throws {
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: .loaded(.clean)) {
            ReviewFeature()
        } withDependencies: {
            $0.externalEditor.open = { file, _, _ in opened.withValue { $0.append(file) } }
        }
        store.exhaustivity = .off
        try #require(store.state.fileHeader == nil)

        await store.press(settling: .o)

        opened.withValue { #expect($0.isEmpty) }
    }

    @Test("o over a pull request opens its own diff on github.com, anchored at this file", .tags(.openOnGitHub))
    func oOpensThePullRequestOnGitHub() async throws {
        let opened = LockIsolated<[URL]>([])
        // `ExternalEditor.testValue` is a silent no-op rather than `unimplemented`, so nothing else
        // would fail if the pull-request branch ever fell through into opening Xcode too.
        let editorOpened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: .loaded(.pullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .gitHubPullRequest
            // `WebBrowser.testValue`'s `open` reports an issue if left unoverridden — the desirable
            // direction of failure for a test that reaches this branch.
            $0.webBrowser.open = { url in opened.withValue { $0.append(url) } }
            $0.externalEditor.open = { file, _, _ in editorOpened.withValue { $0.append(file) } }
        }
        store.exhaustivity = .off
        let expected = try #require(
            URL(string: "https://github.com/JulianKahnert/CodeReview/pull/42/files")
        )

        await store.press(settling: .o)

        opened.withValue {
            // The fixture opens on the withheld file, `App/Resources/onboarding.pdf`; the fragment
            // is a literal hex string pasted from `sha256sum`, not the implementation's own
            // arithmetic read back at itself (`PullRequestLocatorTests` pins that separately).
            #expect($0.map(\.absoluteString) == [
                expected.absoluteString + "#diff-95f76dece385d3d6029d7803dcd1114f5fdf7537fd7082318eeddb174962b5a6"
            ])
        }
        editorOpened.withValue { #expect($0.isEmpty) }
    }

    @Test("The card's address opens the pull request's own page, never the Files-changed tab", .tags(.pullRequestAddress))
    func pullRequestOpenRequestedOpensTheOwnURL() async throws {
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: .loaded(.pullRequest)) {
            ReviewFeature()
        } withDependencies: {
            $0.webBrowser.open = { url in opened.withValue { $0.append(url) } }
        }
        store.exhaustivity = .off
        let expected = try #require(URL(string: "https://github.com/JulianKahnert/CodeReview/pull/42"))

        await store.send(.pullRequestOpenRequested)

        // No `/files` and no fragment — what tells this apart from what `o` opens.
        opened.withValue { #expect($0.map(\.absoluteString) == [expected.absoluteString]) }
    }

    // MARK: - Authoring routes by what is under review

    @Test("i and t open insert over a working tree and the composer over a pull request", .tags(.commentComposer))
    func authoringRoutesByWhatIsUnderReview() async throws {
        let files = [hunked(lines: [.context(0, old: 1, new: 1, "kept"), .addition(1, new: 2, "added")])]

        var workingTree = ReviewFeature.State(review: .demoRepository)
        workingTree.apply(ChangeSet(files: files))
        workingTree.setFocus(.diff)
        let local = TestStore(initialState: workingTree) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .reading(files)
        }
        local.exhaustivity = .off
        await local.press(settling: .i)
        // Unchanged locally: `i` still opens a session over the file's own content (ADR-010).
        #expect(local.state.focus == .insert)
        #expect(local.state.diff.comments == nil)

        let review = TestStore(initialState: pullRequest(reviewing: files)) { ReviewFeature() }
        review.exhaustivity = .off
        await review.press(settling: .i)
        // No file to type into, so the same key opens the composer — and never insert mode.
        #expect(review.state.focus == .diff)
        #expect(review.state.diff.editor.session == nil)
        let draft = try #require(review.state.diff.comments?.content.draft)
        #expect(draft.kind == .newThread)
        // `i` seeds the hunk's new side; `t` would not.
        #expect(draft.suggestion == "kept\nadded")
        // No review-marker line in front of it: a pull request's comment is not going into a file,
        // so it has no language to be a comment in.
        #expect(draft.body.isEmpty)
    }

    @Test(
        "A pull request's i seeds the composer at the top visible row, not the hunk's first change",
        .tags(.lineAnchoredEdit)
    )
    func prComposerSeedsFromTheTopVisibleRow() async throws {
        let files = [ChangedFile(
            path: "a.txt",
            change: .modified,
            diff: .text([hunk(id: 0, covering: 1...9, changing: [3, 6])])
        )]
        var state = pullRequest(reviewing: files)
        // Line 4, a context row between the two changes: the seed is the next change past it,
        // exactly as it is for the working tree's `EditSession` anchor (ADR-003).
        state.diff.topVisibleRowID = rowID("h0l4")
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(settling: .i)

        #expect(store.state.diff.comments?.draft?.target == .newThread(line: 6))
    }

    @Test("i and t in file-mode open a draft anchored to the whole file", .tags(.wholeFileComment))
    func fileModeOpensAWholeFileDraft() async throws {
        let files = [hunked(lines: [.addition(0, new: 1, "added")])]
        let store = TestStore(initialState: pullRequest(reviewing: files, focus: .fileList)) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(settling: .t)

        // The layer a hunk's composer opens in, with a draft the host will anchor to the file.
        let draft = try #require(store.state.diff.comments?.draft)
        #expect(draft.target == .wholeFile)
        #expect(draft.line == nil)
        // Prose alone: a remark about the file names no lines to propose a replacement for.
        #expect(draft.suggestion == nil)
        #expect(store.state.diff.comments?.content.draft?.kind == .wholeFile)
        // No file to type into, so insert stays unreachable here (ADR-010).
        #expect(store.state.diff.editor.session == nil)
    }

    @Test("The whole-file draft reaches the seam as the file's own target", .tags(.wholeFileComment))
    func theWholeFileDraftReachesTheSeam() async throws {
        let notes = LockIsolated<[Annotation]>([])
        let store = TestStore(
            initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])], focus: .fileList)
        ) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .annotating(notes)
        }
        store.exhaustivity = .off

        await store.press(settling: .i)
        await store.send(.diff(.comments(.bodyChanged("this file is doing two jobs"))))
        await store.press(settling: .return, [.command])

        #expect(notes.value == [Annotation(
            path: "Sources/App.swift",
            target: .wholeFile,
            text: "this file is doing two jobs"
        )])
    }

    @Test("A file with no text diff still takes a whole-file comment", .tags(.wholeFileComment))
    func aWithheldPatchStillTakesAWholeFileComment() async throws {
        let files = [ChangedFile(path: "big.json", change: .modified, diff: .unavailable)]
        let store = TestStore(initialState: pullRequest(reviewing: files, focus: .fileList)) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(settling: .t)

        // The host anchors it to the file, so a diff it withheld is no obstacle.
        #expect(store.state.diff.comments?.draft?.target == .wholeFile)
    }

    @Test("i refuses on a residue hunk: nothing on disk for an edit to land in", .tags(.residueRows))
    func insertRefusesOnResidue() async throws {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [residueFile("a.txt")]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(settling: .i)

        #expect(store.state.focus == .diff)
        #expect(store.state.diff.editor.session == nil)
    }

    @Test("Space on a residue hunk asks the seam to mark that hunk", .tags(.residueRows))
    func spaceOnResidueReachesTheSeamAsAHunkMark() async throws {
        let marks = LockIsolated<[(path: String, hunk: DiffHunk.ID?, viewed: Bool)]>([])
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [residueFile("a.txt")]))
        state.setFocus(.diff)
        var client = ReviewAdapter.quiet
        client.setViewed = { _, target, viewed in
            let hunk: DiffHunk.ID? = if case let .hunk(_, hunk) = target { hunk.id } else { nil }
            marks.withValue { $0.append((target.path, hunk, viewed)) }
        }
        let store = TestStore(initialState: state) { ReviewFeature() } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.pressSpace()

        let recorded = try #require(marks.value.first)
        #expect(marks.value.count == 1)
        #expect(recorded.path == "a.txt")
        #expect(recorded.hunk == 0)
        #expect(recorded.viewed)
    }

    @Test("t opens the composer with prose alone, and no marker in front of it")
    func theTodoKeyOpensProseAlone() async throws {
        let store = TestStore(
            initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])
        ) {
            ReviewFeature()
        }
        store.exhaustivity = .off

        await store.press(settling: .t)

        let draft = try #require(store.state.diff.comments?.content.draft)
        #expect(draft.suggestion == nil)
        #expect(draft.body.isEmpty)
    }

    @Test("Committing a draft reaches the seam and restarts the read", .tags(.commentComposer))
    func aCommittedDraftReachesTheSeam() async throws {
        let notes = LockIsolated<[Annotation]>([])
        var client = ReviewAdapter.quiet
        client.write = { _, contribution in
            guard case let .remark(note) = contribution else { return .posted }
            notes.withValue { $0.append(note) }
            return .posted
        }
        let store = TestStore(initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("why is this here?"))))
        // ⌘⏎ inside the composer saves it — one ring at a time, so the layer stays up.
        await store.press(settling: .return, [.command])

        #expect(notes.value == [Annotation(path: "Sources/App.swift", target: .newThread(line: 1), text: "why is this here?")])
        #expect(store.state.diff.comments != nil)
        #expect(store.state.diff.comments?.hasDraft == false)
        // Nothing here touches focus: the layer is not a `Focus` case.
        #expect(store.state.focus == .diff)
    }

    @Test("Esc throws the draft away and closes the layer it was inside", .tags(.commentComposer))
    func escapeDiscardsTheDraftAndClosesTheLayer() async throws {
        let notes = LockIsolated<[Annotation]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .annotating(notes)
        }
        store.exhaustivity = .off

        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("never mind"))))
        await store.press(settling: .escape)

        // Nothing on its way to the host, and nothing left to save it: a discard is immediate and
        // silent, whatever was typed.
        #expect(notes.value.isEmpty)
        // One press, both rings: the layer goes and the draft goes with it.
        #expect(store.state.diff.comments == nil)
        #expect(store.state.focus == .diff)
    }

    @Test("⌘⏎ saves the draft rather than opening the verdict overlay", .tags(.commentComposer))
    func theSaveKeyReachesTheDraftAndNotTheVerdict() async throws {
        let notes = LockIsolated<[Annotation]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .annotating(notes)
        }
        store.exhaustivity = .off

        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("why is this here?"))))
        await store.press(settling: .return, [.command])

        #expect(notes.value.map(\.text) == ["why is this here?"])
        // The submit meaning is unreachable while there is something to save (ADR-008).
        #expect(store.state.submit == nil)
        #expect(store.state.diff.comments?.hasDraft == false)
    }

    @Test("A refused draft keeps the layer up, with the host's words and the reviewer's")
    func aRefusedDraftKeepsTheLayerUp() async throws {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        var client = ReviewAdapter.quiet
        client.write = { _, _ in throw refusal }
        let store = TestStore(initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("keep this"))))
        await store.press(settling: .return, [.command])

        #expect(store.state.diff.comments?.failure == refusal.localizedDescription)
        #expect(store.state.diff.comments?.content.draft?.body == "keep this")
    }

    @Test("Esc while the comment is in flight leaves, and the refusal brings the layer back",
          .tags(.pendingComment))
    func anEscapeMidFlightLeavesAndTheRefusalReopens() async throws {
        try await leavingMidFlight(with: .escape)
    }

    @Test("c while the comment is in flight leaves the same way Esc does", .tags(.pendingComment))
    func closingMidFlightLosesNothingEither() async throws {
        try await leavingMidFlight(with: .c)
    }

    /// The two keys that leave the layer, held against each other: the press that used to be
    /// swallowed and the one that used to drop the answer on the floor.
    private func leavingMidFlight(with key: KeyInput.Key) async throws {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        let (answers, answer) = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.write = { _, _ in
            for await _ in answers {}
            throw refusal
        }
        let store = TestStore(initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("keep this"))))
        // Drained rather than settled: the write is deliberately still in flight, so waiting for
        // the effects to finish would wait for the release below.
        await store.press(.return, [.command])
        await store.skipReceivedActions(strict: false)
        // The words are on screen while they travel, in the list rather than in the composer.
        try #require(store.state.diff.comments?.isSaving == true)
        #expect(store.state.diff.comments?.content.pending?.body == "keep this")

        await store.press(key)
        await store.skipReceivedActions(strict: false)
        #expect(store.state.diff.comments == nil)

        answer.finish()
        await store.settle()

        // The refusal re-opens the layer it no longer has, with the words back where they were
        // typed — which is what makes leaving safe.
        #expect(store.state.diff.comments?.failure == refusal.localizedDescription)
        #expect(store.state.diff.comments?.content.draft?.body == "keep this")
    }

    @Test("A refusal reaches the file it was written on, even from another file", .tags(.pendingComment))
    func aRefusalTakesTheReviewerBackToTheFileItBelongsTo() async throws {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        let (answers, answer) = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.write = { _, _ in
            for await _ in answers {}
            throw refusal
        }
        let files = [hunked(lines: [.addition(0, new: 1, "added")]), changed("b.txt", hunks: 2)]
        let store = TestStore(initialState: pullRequest(reviewing: files)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("keep this"))))
        await store.press(.return, [.command])
        await store.skipReceivedActions(strict: false)
        // Selecting another file closes the layer, and the comment stays on its way.
        await store.send(.fileTree(.fileSelected("b.txt")))
        await store.skipReceivedActions(strict: false)
        try #require(store.state.diff.comments == nil)

        answer.finish()
        await store.settle()

        // The words are about the other file, so the refusal takes the selection back with it — the
        // popover anchors in the rendered diff, and the rendered diff is the selected file's.
        #expect(store.state.selectedFileID == "Sources/App.swift")
        #expect(store.state.diff.comments?.content.draft?.body == "keep this")
    }

    @Test("A refusal that finds another file's layer parks in it and takes nothing away",
          .tags(.pendingComment))
    func aRefusalParksOnTheLayerThatIsOpen() async throws {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        let (answers, answer) = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.write = { _, _ in
            for await _ in answers {}
            throw refusal
        }
        let files = [hunked(lines: [.addition(0, new: 1, "added")]), changed("b.txt", hunks: 2)]
        let store = TestStore(initialState: pullRequest(reviewing: files)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("keep this"))))
        await store.press(.return, [.command])
        await store.skipReceivedActions(strict: false)
        // Off to another file, where a second comment is already being written when the answer lands.
        await store.send(.fileTree(.fileSelected("b.txt")))
        await store.press(settling: .return)
        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("about b"))))
        try #require(store.state.diff.comments?.path == "b.txt")

        answer.finish()
        await store.settle()

        // Neither is lost: the reviewer keeps the file, the layer and the sentence they are typing,
        // and the refused words are readable in that list, named by the file they were written on.
        #expect(store.state.selectedFileID == "b.txt")
        #expect(store.state.diff.comments?.path == "b.txt")
        #expect(store.state.diff.comments?.content.draft?.body == "about b")
        let parked = try #require(store.state.diff.comments?.content.pending)
        #expect(parked.body == "keep this")
        #expect(parked.otherPath == "Sources/App.swift")
        #expect(parked.failure == refusal.localizedDescription)
    }

    @Test("A refusal on the file the reviewer never left keeps the line layer up", .tags(.pendingComment))
    func aSameFileRefusalLeavesTheLineLayerAlone() async throws {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        let (answers, answer) = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.write = { _, _ in
            for await _ in answers {}
            throw refusal
        }
        let store = TestStore(initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(settling: .l)
        try #require(store.state.focus == .lines)
        await store.press(settling: .t)
        await store.send(.diff(.comments(.bodyChanged("keep this"))))
        await store.press(.return, [.command])
        await store.skipReceivedActions(strict: false)
        await store.press(.escape)
        await store.skipReceivedActions(strict: false)

        answer.finish()
        await store.settle()

        // The layer comes back, and the layer *under* it is untouched: re-selecting a file the
        // reviewer never left would close the line layer beneath them (ADR-008).
        #expect(store.state.diff.comments?.content.draft?.body == "keep this")
        #expect(store.state.diff.lineMode != nil)
        #expect(store.state.focus == .lines)
    }

    @Test("A refused reply re-opens on the thread it answers, not on the first one", .tags(.pendingComment))
    func aRefusedReplyReopensOnItsOwnThread() async throws {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewComment",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        let (answers, answer) = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.write = { _, _ in
            for await _ in answers {}
            throw refusal
        }
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 2)])
        state.writeThreads([
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: []),
            ReviewThread(id: "T2", path: "a.txt", anchor: .line(2, side: .new), comments: [])
        ])
        let store = TestStore(initialState: state) { ReviewFeature() } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        await store.press(settling: .c)
        await store.press(settling: .j)
        try #require(store.state.diff.comments?.selection == "T2")
        await store.press(settling: .i)
        await store.send(.diff(.comments(.bodyChanged("still true"))))
        await store.press(.return, [.command])
        await store.skipReceivedActions(strict: false)
        await store.press(.escape)
        await store.skipReceivedActions(strict: false)

        answer.finish()
        await store.settle()

        // The popover anchors where the answer belongs: on the first thread it would point at code
        // the remark is not about, with a composer that posts somewhere else.
        #expect(store.state.diff.comments?.selection == "T2")
        #expect(store.state.diff.comments?.content.draft?.body == "still true")
    }

    @Test("A refusal for a file that has left the review is dropped rather than re-opening one",
          .tags(.pendingComment))
    func aRefusalForAVanishedFileOpensNothing() async throws {
        let refusal = ReviewError.commandFailed(
            command: "POST /graphql addPullRequestReviewThread",
            status: 422,
            message: "pull_request_review_thread.line must be part of the diff"
        )
        let store = TestStore(initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])) {
            ReviewFeature()
        }
        store.exhaustivity = .off

        await store.send(.commentSaved(
            .failure(refusal),
            Annotation(path: "Sources/Gone.swift", target: .newThread(line: 1), text: "keep this"),
            review: store.state.review
        ))

        // There is no diff to anchor a popover in, so the answer stops here rather than selecting
        // a file that is not under review.
        #expect(store.state.diff.comments == nil)
        #expect(store.state.selectedFileID == "Sources/App.swift")
    }

    @Test("Esc with the layer open and nothing typed closes the layer and no more")
    func escapeWithNoDraftClosesTheLayer() async throws {
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 2)])
        state.writeThreads([ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: [])])
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(settling: .c)
        try #require(store.state.diff.comments != nil)

        await store.press(settling: .escape)
        #expect(store.state.diff.comments == nil)
        // One ring, and the pane behind it keeps the keyboard.
        #expect(store.state.focus == .diff)
    }

    @Test("An answer from a review the reviewer has left lands nowhere")
    func aLateCommentAnswerIsIgnored() async throws {
        var state = pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])
        state.diff.toggleComments()
        // A file with no threads still opens the layer: `c` is how the empty state is reached.
        try #require(state.diff.comments != nil)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off
        let elsewhereURL = try #require(URL(string: "https://github.com/octo/review/pull/99"))
        let elsewhere = ReviewRef.pullRequest(try #require(PullRequestLocator(url: elsewhereURL)))
        let refusal = ReviewError.commandFailed(command: "POST /graphql", status: 422, message: "nope")

        await store.send(.commentSaved(
            .failure(refusal),
            Annotation(path: "Sources/App.swift", target: .newThread(line: 1), text: "x"),
            review: elsewhere
        ))
        await store.settle()

        #expect(store.state.diff.comments?.failure == nil)
    }

    @Test("c is unbound over a working tree, and every marker and count stays empty there")
    func theLayerDoesNotExistOverAWorkingTree() async {
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [changed("a.txt", hunks: 2)]))
        state.setFocus(.diff)
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        #expect(store.state.handles(KeyInput(.c)) == false)
        await store.press(settling: .c)

        #expect(store.state.diff.comments == nil)
        #expect(store.state.threads.isEmpty)
        #expect(store.state.fileTree.commentCounts.isEmpty)
    }

    @Test("⌘Z belongs to the composer while one is open, and to nothing in a pull request otherwise")
    func undoBelongsToTheComposer() async throws {
        let store = TestStore(initialState: pullRequest(reviewing: [hunked(lines: [.addition(0, new: 1, "added")])])) {
            ReviewFeature()
        }
        store.exhaustivity = .off

        // There is no file edit to invert in a pull request, whatever is open.
        #expect(store.state.canUndoLastEdit == false)
        #expect(store.state.hasHandedOverKeyboard == false)

        await store.press(settling: .t)
        // The composer's own text view owns an `UndoManager`, so the menu forwards to it (ADR-010's
        // in-session tier, in a new place).
        #expect(store.state.hasHandedOverKeyboard)
        #expect(store.state.canUndoLastEdit == false)

        await store.press(settling: .escape)
        #expect(store.state.hasHandedOverKeyboard == false)
    }
}

// MARK: - Fixtures

extension URL {
    static let demoRepository = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
    /// The identity `credentialRefused(pullRequest:)` carries — a plain `URL`, unlike the ref that
    /// puts a review in PR mode below (`ReviewRef.demoPullRequest`, ADR-005).
    static let demoPullRequest = DemoRepository.pullRequestURL
}

extension ReviewRef {
    /// `static var`, not `static let`: `GrantStore` is per-scope (ADR-011), and a value frozen
    /// once, globally, would answer to whichever test touched it first, not the one asking.
    static var demoRepository: ReviewRef { .workingTree(WorkingTreeGrants.grantForTesting(.demoRepository)) }
    /// The pull request a PR-mode case is opened with — the same ref `DemoRepository.pullRequest`
    /// resolves to below the seam (ADR-005, ADR-005).
    static let demoPullRequest = DemoRepository.pullRequest.ref
}

extension ReviewFeature.State {
    /// A fixture's window title is never under test, so every case that does not care names one
    /// literal here rather than repeating it at each of the suite's call sites.
    init(review: ReviewRef, context: DiffContext = .default) {
        self.init(review: review, displayName: "Fixture", context: context)
    }
}

/// A review of a pull request over hand-built files: the same shapes `file` and `changed` produce,
/// opened with a pull request's URL and focused on the diff, where the PR-only keys act.
@MainActor
func pullRequest(
    reviewing files: [ChangedFile],
    focus: ReviewFeature.Focus = .diff
) -> ReviewFeature.State {
    var state = ReviewFeature.State(review: .demoPullRequest)
    state.apply(ChangeSet(files: files))
    state.focus = focus
    return state
}

/// A review of a working tree over hand-built files, already loaded — what the tree, marking and
/// filter suites press their keys against. The switch stays off here regardless of its own
/// default, since `MarkAdvanceTests` is the suite that tests it, and a mark spending an
/// unexpected step of motion would misread as this fixture's own bug in every other suite.
@MainActor
func reviewing(_ files: [ChangedFile]) -> ReviewFeature.State {
    resetMovesOnAfterMarking()
    var state = ReviewFeature.State(review: .demoRepository)
    state.apply(ChangeSet(files: files))
    return state
}

/// Written false against the real, process-wide key a suite with no `.dependencies` isolation of
/// its own reads: a raw `ReviewFeature.State(review:)` construction reads it directly, bypassing
/// `reviewing(_:)`, so a suite of tests unrelated to `MarkAdvanceTests`'s own claim needs this
/// call once, in its own `init()`, rather than one write per construction.
@MainActor
func resetMovesOnAfterMarking() {
    @Shared(.appStorage(SettingsFeature.moveOnAfterMarkingKey)) var movesOnAfterMarking = true
    $movesOnAfterMarking.withLock { $0 = false }
}

extension FileContent {
    /// The file a rendered row stands for; `nil` for a folder row.
    var listedFileID: ChangedFile.ID? {
        guard case let .file(file) = kind else { return nil }
        return file.id
    }
}

extension ReviewAdapter {
    /// A scripted sequence: the first result is the state the review loads, every later
    /// one is a live update. Covers what the demo fixtures deliberately do not model —
    /// arbitrary file sets and failures — without adding a case to the catalogue, which
    /// would pull a new reference image in with it.
    /// Scripted as `[ChangedFile]` and wrapped here: every case predates the notice a remote host
    /// can attach, and none of them is about one.
    static func emitting(_ results: [Result<[ChangedFile], any Error>]) -> Self {
        // On top of the unimplemented base, so a test that strays onto an endpoint it
        // did not script — `write`, say — fails loudly instead of passing silently.
        var client = Self()
        client.changedFiles = { _, _, _ in
            guard let first = results.first else { return ChangeSet(files: []) }
            return ChangeSet(files: try first.get())
        }
        client.changes = { _, _, _ in
            AsyncStream { continuation in
                for result in results {
                    continuation.yield(result.map { ChangeSet(files: $0) })
                }
                continuation.finish()
            }
        }
        return client
    }

    /// `changes` consumes one scripted state per subscription start, so the restart after a
    /// commit sees the re-diffed content — `.demo`'s replay would re-yield from the top.
    ///
    /// `reading` is what `i`/`t` need before a session can open now (ADR-010): the files whose
    /// hunks are stitched into whole-file text, mirroring `DemoRepository`'s own fallback. Pass
    /// the same list `state.apply(ChangeSet(files:))` was given — kept current as `rereads` are
    /// consumed, so a second `i` after a landed write reads the re-diffed content, not the first.
    static func editing(
        rereads: LockIsolated<[[ChangedFile]]> = LockIsolated([]),
        edits: LockIsolated<[FileEdit]> = LockIsolated([]),
        failure: ReviewError? = nil,
        reading files: [ChangedFile] = []
    ) -> Self {
        let current = LockIsolated(files)
        var client = Self()
        client.read = { _, path in try stitchedContent(of: path, in: current.value) }
        client.changes = { _, _, _ in
            AsyncStream { continuation in
                if let next = rereads.withValue({ $0.isEmpty ? nil : $0.removeFirst() }) {
                    current.setValue(next)
                    continuation.yield(.success(ChangeSet(files: next)))
                }
                continuation.finish()
            }
        }
        client.write = { _, contribution in
            guard case let .text(text) = contribution else {
                Issue.record("unexpected \(contribution)")
                return .posted
            }
            if let failure {
                throw failure
            }
            let edit = FileEdit(text)
            edits.withValue { $0.append(edit) }
            return .written(inverse: edit.inverse)
        }
        return client
    }

    /// `read` alone, stitched from `files`' own hunks (ADR-010) — for a test that opens a session
    /// but never commits, so the unimplemented `write` still fails it loudly if one is attempted.
    static func reading(_ files: [ChangedFile]) -> Self {
        var client = Self()
        client.read = { _, path in try stitchedContent(of: path, in: files) }
        return client
    }

    /// The same answer whatever is asked, with the range each subscription start asked for
    /// recorded — which is the whole of what the range toggle has to prove it changed.
    static func ranging(
        _ asked: LockIsolated<[DiffRange]>,
        answering files: [ChangedFile]
    ) -> Self {
        var client = Self()
        client.changes = { _, _, range in
            asked.withValue { $0.append(range) }
            return AsyncStream { continuation in
                continuation.yield(.success(ChangeSet(files: files)))
                continuation.finish()
            }
        }
        return client
    }

    /// Scripted whole answers, notices and all — `.emitting`'s shape for the cases that *are*
    /// about what the answer admits.
    static func admitting(_ answers: [ChangeSet]) -> Self {
        var client = Self()
        client.changes = { _, _, _ in
            AsyncStream { continuation in
                for answer in answers {
                    continuation.yield(.success(answer))
                }
                continuation.finish()
            }
        }
        return client
    }

    /// The verdict endpoint, recording what it was asked to submit. On `.quiet`, so the re-read a
    /// landed verdict triggers yields nothing the case did not ask about.
    static func submitting(
        _ verdicts: LockIsolated<[ReviewVerdict]>,
        messages: LockIsolated<[String]>? = nil,
        failure: ReviewError? = nil
    ) -> Self {
        var client = Self.quiet
        client.conclude = { _, verdict, message in
            verdicts.withValue { $0.append(verdict) }
            messages?.withValue { $0.append(message) }
            if let failure {
                throw failure
            }
        }
        return client
    }

    /// The annotation endpoint, recording every note it was handed — the attempt included, so a
    /// refused note can be checked against what left for the seam.
    static func annotating(
        _ notes: LockIsolated<[Annotation]>,
        failure: ReviewError? = nil
    ) -> Self {
        var client = Self.quiet
        client.write = { _, contribution in
            guard case let .remark(note) = contribution else {
                Issue.record("unexpected \(contribution)")
                return .posted
            }
            notes.withValue { $0.append(note) }
            if let failure {
                throw failure
            }
            return .posted
        }
        return client
    }

    /// One answer per context size, which is what the context re-read asks of the seam.
    static func answering(_ files: @escaping @Sendable (DiffContext) -> [ChangedFile]) -> Self {
        var client = Self()
        client.changedFiles = { _, context, _ in ChangeSet(files: files(context)) }
        client.changes = { _, context, _ in
            AsyncStream { continuation in
                continuation.yield(.success(ChangeSet(files: files(context))))
                continuation.finish()
            }
        }
        return client
    }
}

/// Stitches a fixture's hunks' new-side lines into whole-file text — the read a test needs for a
/// fixture this suite never wrote to disk, mirroring `DemoRepository`'s own fallback (ADR-010).
/// Gaps between hunks are filled with blank lines, so a hunk's `newStart` still lands on its own
/// line of the result.
func stitchedContent(of path: String, in files: [ChangedFile]) throws -> FileText {
    guard let file = files.first(where: { $0.path == path }) else {
        throw ReviewError.editRefused(path: path, reason: "no fixture text for \(path)")
    }
    var lines: [String] = []
    var hasTrailingNewline = true
    for hunk in file.hunks.sorted(by: { $0.newStart < $1.newStart }) {
        while lines.count + 1 < hunk.newStart {
            lines.append("")
        }
        for (index, line) in hunk.lines.enumerated() {
            guard line.kind == .context || line.kind == .addition else { continue }
            lines.append(line.text)
            let next = hunk.lines.index(after: index)
            hasTrailingNewline = !(hunk.lines.indices.contains(next) && hunk.lines[next].kind == .noNewline)
        }
    }
    return FileText(lines: lines, hasTrailingNewline: hasTrailingNewline)
}

/// One file with three changes, the first two ten lines apart — so their hunks merge into
/// one once the context reaches five lines either way, which is the case the line anchor
/// exists for: the hunk the reviewer sits on changes position under them.
func merging(at context: DiffContext) -> [ChangedFile] {
    let merged: Bool = switch context {
    case .full: true
    case let .lines(count): count >= 5
    }
    let hunks: [DiffHunk] = merged
        ? [
            hunk(id: 0, covering: 1...30, changing: [10, 20]),
            hunk(id: 1, covering: 50...70, changing: [60])
        ]
        : [
            hunk(id: 0, covering: 7...13, changing: [10]),
            hunk(id: 1, covering: 17...23, changing: [20]),
            hunk(id: 2, covering: 57...63, changing: [60])
        ]
    return [ChangedFile(path: "Sources/App.swift", change: .modified, diff: .text(hunks))]
}

/// A hunk covering `range`, with a one-for-one modification on each line in `changes` and
/// context around it — the shape a wider context merges, and the one a line-based anchor
/// has to survive.
func hunk(id: Int, covering range: ClosedRange<Int>, changing changes: Set<Int> = []) -> DiffHunk {
    var lines: [DiffLine] = []
    for number in range {
        if changes.contains(number) {
            lines.append(.removal(lines.count, old: number, "line \(number)"))
            lines.append(.addition(lines.count, new: number, "line \(number) changed"))
        } else {
            lines.append(.context(lines.count, old: number, new: number, "line \(number)"))
        }
    }
    return DiffHunk(
        id: id,
        oldStart: range.lowerBound,
        oldCount: range.count,
        newStart: range.lowerBound,
        newCount: range.count,
        heading: "",
        lines: lines
    )
}

/// A file whose single hunk is taller than any pane — what the half-page scroll exists for.
func tall(_ path: String, lines: Int) -> ChangedFile {
    ChangedFile(
        path: path,
        change: .modified,
        diff: .text([hunk(id: 0, covering: 1...lines, changing: [lines / 2])])
    )
}

/// A file of one-line hunks, one per entry in `texts`, ten lines apart — far enough that no two of
/// them can merge at the review's context size. The changed *text* is what distinguishes them, so a
/// test that rewrites one hunk names it here, and `startingAt` shifts every hunk without changing
/// any of them, which is what an edit above one does.
func file(
    _ path: String,
    changing texts: [String],
    change: FileChange = .modified,
    startingAt first: Int = 1
) -> ChangedFile {
    ChangedFile(
        path: path,
        change: change,
        diff: .text(
            texts.enumerated().map { index, text in
                let line = first + index * 10
                return DiffHunk(
                    id: index,
                    oldStart: line,
                    oldCount: 1,
                    newStart: line,
                    newCount: 1,
                    heading: "",
                    lines: [.removal(0, old: line, "original"), .addition(1, new: line, text)]
                )
            }
        )
    )
}

/// A one-line modification, which is all the selection and tree assertions need.
func changed(_ path: String, _ text: String = "changed") -> ChangedFile {
    changed(path, hunks: 1, text: text)
}

/// The same, cut into `hunks` one-line hunks: a single-hunk file has nowhere to move to. No two of
/// them are identical, so a marking assertion is about the behaviour under test rather than about
/// the twin-reconciliation path.
func changed(_ path: String, hunks: Int, text: String = "changed") -> ChangedFile {
    file(path, changing: (0..<hunks).map { "\(text) \($0 + 1)" })
}

/// A file the review lists but cannot cut into hunks — the case the hunk derivation cannot
/// cover (ADR-009).
func binary(_ path: String, change: FileChange = .added) -> ChangedFile {
    ChangedFile(path: path, change: change, diff: .binary)
}

/// A file around one hand-built hunk — the exact line shapes insert-mode entry has to read
/// (ADR-010): removals and the no-newline marker beside the new-side slice.
func hunked(
    _ path: String = "Sources/App.swift",
    change: FileChange = .modified,
    newStart: Int = 1,
    lines: [DiffLine]
) -> ChangedFile {
    let hunk = DiffHunk(
        id: 0,
        oldStart: newStart,
        oldCount: lines.filter { $0.kind == .context || $0.kind == .removal }.count,
        newStart: newStart,
        newCount: lines.filter { $0.kind == .context || $0.kind == .addition }.count,
        heading: "",
        lines: lines
    )
    return ChangedFile(path: path, change: change, diff: .text([hunk]))
}

/// A file whose one hunk is index residue — staged content with nothing on disk for a mark, a
/// line cursor or an edit to reach (ADR-007).
func residueFile(_ path: String = "a.txt", change: FileChange = .modified) -> ChangedFile {
    ChangedFile(
        path: path,
        change: change,
        diff: .text([
            DiffHunk(
                id: 0,
                oldStart: 1,
                oldCount: 1,
                newStart: 1,
                newCount: 0,
                heading: "",
                lines: [.removal(0, old: 1, "staged")],
                isIndexResidue: true
            )
        ])
    )
}
