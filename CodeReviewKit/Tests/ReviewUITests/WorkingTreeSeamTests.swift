import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterLocal
import Testing
import TestSupport

@testable import ReviewUI

/// One case that drives a real repository and `ReviewAdapterLocal`'s own seam all the way into
/// the reducer: `ReviewAdapterLocalTests` covers the seam's own emissions, and this is the one
/// place that also covers what the review renders from them. A test-only dependency `ReviewUI`
/// itself never takes.
@Suite("Working tree seam", .tags(.liveReload))
struct WorkingTreeSeamTests {
    @Test("A terminal partial stage arrives as a seam the review renders split", .timeLimit(.minutes(1)))
    func aRealPartialStageArrivesAsASeam() async throws {
        try await withTemporaryRepository { repository in
            func content(_ changes: [Int: String]) -> String {
                (1...10).map { "\(changes[$0] ?? "line \($0)")\n" }.joined()
            }
            try repository.commit(["a.txt": content([:])])
            try repository.write(content([3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            let stream = withDependencies {
                $0.continuousClock = ContinuousClock()
            } operation: {
                ReviewAdapter.libGit2.changes(
                    .workingTree(WorkingTreeGrants.grantForTesting(repository.root)),
                    .default,
                    .all
                )
            }
            var results = stream.makeAsyncIterator()
            let unstaged = try #require(await results.next()).get().files
            try #require(unstaged.first?.hunks.first?.changeRuns.count == 2)

            // The review is open on the whole hunk while a terminal stages the first run —
            // what `git add -p`'s `s` leaves behind.
            var state = ReviewFeature.State(review: .workingTree(WorkingTreeGrants.grantForTesting(repository.root)))
            state.apply(ChangeSet(files: unstaged))
            state.setFocus(.diff)
            try #require(state.diff.atomOrder.count == 1)

            try repository.write(content([3: "LINE 3"]), to: "a.txt")
            try repository.git(["add", "a.txt"])
            try repository.write(content([3: "LINE 3", 6: "LINE 6"]), to: "a.txt")

            // The three writes may coalesce into one debounced read or arrive as several —
            // the emission carrying the seam is the one this asserts on.
            var seam: [ChangedFile] = []
            while let next = await results.next() {
                let files = try next.get().files
                if files.first?.hunks.first?.viewedRuns == [true, false] {
                    seam = files
                    break
                }
            }

            state.apply(ChangeSet(files: seam))
            // The derived split arrives with no key pressed, and the highlight re-anchors
            // inside the hunk it was on (ADR-003, ADR-009).
            #expect(state.diff.atomOrder.count == 2)
            #expect(state.diff.highlightedLocation == DiffFeature.HunkLocation(hunk: 0, run: 0))
            #expect(state.fileTree.partiallyViewedFileIDs.contains("a.txt"))
        }
    }
}
