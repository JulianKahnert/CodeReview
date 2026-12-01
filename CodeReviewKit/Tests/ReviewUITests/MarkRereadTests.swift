import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import Models
import ReviewAdapterLocal
import Testing
import TestSupport

@testable import ReviewAdapterGitHub
@testable import ReviewUI

/// A landed mark restarts the subscription itself (`ReviewFeature`'s `.applied`), so the answer that
/// re-reads the review arrives a moment after the checkbox flipped — and whatever the store did not
/// keep is gone from the row that showed it. Both modes, side by side, because the whole question is
/// whether the two stores answer the same way.
@Suite("Marks across the re-read")
struct MarkRereadTests {
    /// One hunk cut into two change runs, the first of them a single added line — so one `Space` in
    /// the line layer covers that run whole and nothing else.
    private var splitPatch: String {
        """
        @@ -1,4 +1,5 @@
         one
        +ONE AND A HALF
         two
        -three
        +THREE
         four
        """
    }

    /// `splitPatch` with a second hunk, so a *hunk* mark leaves the file short of covered and has to
    /// come back from the overlay rather than from the file flag it would otherwise flip.
    private var twoHunkSplitPatch: String {
        """
        \(splitPatch)
        @@ -20,3 +20,3 @@
         twenty
        -twentyone
        +TWENTYONE
         twentytwo
        """
    }

    // MARK: - A pull request

    @Test("A line mark still reads staged after the re-read it triggers", .tags(.pullRequestMarks, .lineStaging))
    @MainActor
    func aLineMarkSurvivesThePullRequestReread() async throws {
        let store = try pullRequestStore(splitPatch)
        store.exhaustivity = .off

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success)
        // Into the diff, then one ring further in: the hunk's lines under a cursor (ADR-009).
        await store.press(settling: .l)
        await store.press(settling: .l)
        let cursor = try #require(store.state.diff.lineMode?.cursor)

        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.marking.delegate.applied)
        try #require(isStaged(cursor, in: store.state) == true, "the mark has to land before it can revert")

        await store.receive(\.changedFilesResponse.success)
        #expect(isStaged(cursor, in: store.state) == true)
        #expect(fileMark(of: "a.swift", in: store.state) == .partiallyViewed)
    }

    @Test("A sub-hunk mark still reads viewed after the re-read it triggers", .tags(.pullRequestMarks, .runSeam))
    @MainActor
    func aRunMarkSurvivesThePullRequestReread() async throws {
        let store = try pullRequestStore(splitPatch)
        store.exhaustivity = .off

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.success)
        // Staging the first run's only change line is what cuts the hunk into sub-hunks for the rest
        // of the session (ADR-009). The arrangement, not the assertion.
        await store.press(settling: .l)
        await store.press(settling: .l)
        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.changedFilesResponse.success)
        await store.press(settling: .escape)
        try #require(store.state.diff.atomOrder.count == 2, "the hunk has to render split for this to mean anything")
        await store.press(settling: .j)
        try #require(store.state.diff.highlightedLocation?.run == 1)

        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.marking.delegate.applied)
        try #require(runMark(1, in: store.state) == .viewed, "the mark has to land before it can revert")

        await store.receive(\.changedFilesResponse.success)
        #expect(runMark(1, in: store.state) == .viewed)
    }

    @Test(
        "Every granularity comes back from the pull-request seam, whatever the host already holds",
        .tags(.pullRequestMarks),
        arguments: Granularity.allCases, GitHubAPI.ViewedState.allCases
    )
    func everyGranularityComesBackFromTheSeam(
        _ granularity: Granularity,
        _ held: GitHubAPI.ViewedState
    ) async throws {
        let host = try markingHost(twoHunkSplitPatch, holding: held)
        let overlay = MarkOverlay()
        let cache = BlobCache()
        func read() async throws -> ChangedFile {
            let changes = try await GitHubPullRequest.changeSet(
                from: host.api, context: .default, range: .all, overlay: overlay, cache: cache
            )
            return try #require(changes.files.first)
        }

        let file = try await read()
        let target = try granularity.target(of: file)
        try await GitHubPullRequest.setViewed(target, true, from: host.api, overlay: overlay)

        // What the review holds the moment the seam answers, against what the seam hands back next.
        let applied = file.marked(target, viewed: true)
        #expect(try await read().hunks.map(\.viewedLines) == applied.hunks.map(\.viewedLines))
    }

    /// The four shapes of ``MarkTarget``, so a granularity the store cannot keep fails on its own row.
    enum Granularity: String, CaseIterable, Sendable, CustomTestStringConvertible {
        case file
        case hunk
        case run
        case lines

        var testDescription: String { rawValue }

        func target(of file: ChangedFile) throws -> MarkTarget {
            let hunk = try #require(file.hunks.first)
            switch self {
            case .file: return .file(file)
            case .hunk: return .hunk(file, hunk)
            case .run: return .run(file, hunk, 0)
            case .lines: return .lines(file, hunk, [try #require(hunk.changeLineIDs.first)])
            }
        }
    }

    // MARK: - A working tree

    @Test("A working tree's line mark survives the re-read the same press triggers", .tags(.marksInIndex, .lineStaging))
    func aLineMarkSurvivesTheWorkingTreeReread() async throws {
        try await withTemporaryRepository { repository in
            let committed = (1...10).map { "line \($0)\n" }.joined()
            try repository.commit(["a.txt": committed])
            try repository.write(
                committed
                    .replacingOccurrences(of: "line 3\n", with: "LINE 3\n")
                    .replacingOccurrences(of: "line 6\n", with: "LINE 6\n"),
                to: "a.txt"
            )

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            var state = ReviewFeature.State(review: review)
            state.apply(try await MarkSeam.client.changedFiles(review, .default, .all))
            let file = try #require(state.files.first { $0.path == "a.txt" })
            let hunk = try #require(file.hunks.first)
            let staged = try #require(hunk.lines.first { $0.kind == .addition && $0.text == "LINE 3" })
            let target = MarkTarget.lines(file, hunk, [staged.id])

            // The three steps a `Space` in the line layer takes: the index write, the optimistic
            // apply, and the re-read that lands on top of it.
            try await MarkSeam.setViewed(target, true, repository.root)
            state.applyMark(target, viewed: true)
            state.apply(try await MarkSeam.client.changedFiles(review, .default, .all))

            #expect(isStaged(staged.id, in: state) == true)
            #expect(fileMark(of: "a.txt", in: state) == .partiallyViewed)
        }
    }

    /// The bug this guards: `setViewed` rebuilds the hunk's whole region (ADR-009), so while it
    /// runs the file has nothing staged. A debounced re-read that lands inside that window reports
    /// *every* hunk unviewed, and the ones the reviewer never touched visibly un-fold (ADR-009).
    @Test("A read that lands while a mark is out cannot un-fold a hunk nobody touched", .tags(.marksInIndex))
    @MainActor
    func aReadThatRacesAMarkIsDropped() async throws {
        var file = ChangedFile(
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
                    lines: [.addition(0, new: 1, "one")]
                ),
                DiffHunk(
                    id: 1,
                    oldStart: 9,
                    oldCount: 1,
                    newStart: 9,
                    newCount: 1,
                    heading: "",
                    lines: [.addition(0, new: 9, "nine")]
                )
            ])
        )
        file.setViewed(true, ofHunk: 0)

        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: [file]))
        state.setFocus(.diff)
        try #require(state.diff.collapsedHunkIDs == [0], "hunk 0 is viewed, so it opens folded")

        // The mark on hunk 1 is held open, so it is still in flight when the read arrives.
        let held = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.setViewed = { _, _, _ in for await _ in held.stream { break } }
        let store = TestStore(initialState: state) { ReviewFeature() } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        state.diff.highlight(1)
        await store.send(.diff(.nextAtomRequested))
        await store.send(.keyPressed(KeyInput(.space)))
        await store.receive(\.diff.markFoldApplied)

        // What the index looks like mid-write: nothing staged at all.
        var midWrite = file
        midWrite.setViewed(false, ofHunk: 0)
        await store.send(.changedFilesResponse(.success(ChangeSet(files: [midWrite]))))

        #expect(
            store.state.diff.collapsedHunkIDs.contains(0),
            "hunk 0 was never touched — a read taken mid-write must not open it"
        )

        held.continuation.finish()
        await store.finish()
    }

    // MARK: - Reading what the panes render

    /// Whether the diff pane's row for `line` renders as already staged.
    private func isStaged(_ line: DiffLine.ID, ofHunk hunk: DiffHunk.ID = 0, in state: ReviewFeature.State) -> Bool? {
        guard let file = state.selectedFileID else { return nil }
        let id = HunkContent.Line.id(filename: file, hunkID: hunk, line: line)
        return state.diff.hunkContents.line(id)?.isViewed
    }

    /// The sub-hunk checkbox the separator row carries (ADR-009).
    private func runMark(_ run: Int, ofHunk hunk: DiffHunk.ID = 0, in state: ReviewFeature.State) -> MarkState? {
        guard let file = state.selectedFileID else { return nil }
        let id = HunkContent.id(filename: file, hunkID: hunk, run: run)
        return state.diff.hunkContents.part(id)?.mark
    }

    /// The file pane's checkbox for `path`.
    private func fileMark(of path: String, in state: ReviewFeature.State) -> MarkState? {
        state.fileTree.fileContents.compactMap { content -> MarkState? in
            guard case let .file(row) = content.kind, row.id == path else { return nil }
            return row.mark
        }
        .first
    }

    // MARK: - The scripted host

    @MainActor
    private func pullRequestStore(_ patch: String) throws -> TestStoreOf<ReviewFeature> {
        let host = try markingHost(patch)
        let overlay = MarkOverlay()
        let cache = BlobCache()
        var client = ReviewAdapter()
        // One read per subscription *start* and then finished: the restart a landed mark asks for is
        // the whole subject here, and a live poll would only add a clock to it.
        client.changes = { _, context, range in
            AsyncStream { continuation in
                Task {
                    do {
                        continuation.yield(.success(try await GitHubPullRequest.changeSet(
                            from: host.api, context: context, range: range, overlay: overlay, cache: cache
                        )))
                    } catch {
                        continuation.yield(.failure(error))
                    }
                    continuation.finish()
                }
            }
        }
        client.setViewed = { _, target, viewed in
            try await GitHubPullRequest.setViewed(target, viewed, from: host.api, overlay: overlay)
        }
        let locator = try gitHubLocator()
        return TestStore(initialState: ReviewFeature.State(review: .pullRequest(locator))) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
    }

    /// A scripted github.com that remembers what it was told, so a re-read answers what the last
    /// write left — the read-after-write every one of these cases turns on. `holding` is where the
    /// file starts, because no mutation here ever produces `DISMISSED`.
    private func markingHost(
        _ patch: String,
        path: String = "a.swift",
        holding state: GitHubAPI.ViewedState = .unviewed
    ) throws -> GitHubHost {
        let viewed = LockIsolated(state.rawValue)
        return try gitHubHost { call in
            if call.path.contains("/files") {
                return .json(GitHubFixtures.list([GitHubFixtures.file(path, patch: patch)]))
            }
            guard call.path.contains("/graphql") else { return .json(GitHubFixtures.pullRequest()) }
            if call.body.contains("viewerViewedState") {
                return .graphQL(GitHubFixtures.viewedStates([(path: path, state: viewed.value)]))
            }
            if call.body.contains("FileAsViewed(") {
                viewed.setValue(call.body.contains("unmarkFileAsViewed(") ? "UNVIEWED" : "VIEWED")
                return .graphQL("{\"clientMutationId\": null}")
            }
            return .graphQL(GitHubFixtures.node())
        }
    }
}

/// The working tree's mark seam, addressed the way `ReviewFeature` addresses it. Duplicated from
/// `ReviewAdapterLocalTests/WorkingTreeIndexTests.swift`'s fuller helper of the same name — a test
/// target cannot see another target's sources — trimmed to the one call this file makes.
enum MarkSeam {
    static let client = ReviewAdapter.libGit2

    static func setViewed(_ target: MarkTarget, _ viewed: Bool, _ repository: URL) async throws {
        try await client.setViewed(.workingTree(WorkingTreeGrants.grantForTesting(repository)), target, viewed)
    }
}

extension ChangedFile {
    /// The optimistic write `ReviewFeature.State.applyMark` makes when the seam answers, whichever
    /// shape the mark had — so a test can hold the seam's *next* answer against what the panes were
    /// already showing.
    func marked(_ target: MarkTarget, viewed: Bool) -> Self {
        var file = self
        switch target {
        case let .hunk(_, hunk): file.setViewed(viewed, ofHunk: hunk.id)
        case let .run(_, hunk, run): file.setViewed(viewed, ofRun: run, inHunk: hunk.id)
        case let .lines(_, hunk, ids): file.setViewed(viewed, ofLines: ids, inHunk: hunk.id)
        case .file: file.setViewed(viewed)
        }
        return file
    }
}
