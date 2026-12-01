import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// What the host's answer becomes: the file list the review renders, what the list has to admit
/// about itself, and what of it is already ticked. Every case is scripted — the mapping is where a
/// pull request either lines up with the working-tree implementation or quietly does not.
@Suite("GitHub changed files")
struct GitHubChangedFilesTests {
    // MARK: - The pure mapping

    @Test(
        "GitHub's status becomes the review's own change",
        arguments: [
            ("added", FileChange.added),
            ("removed", .deleted),
            ("modified", .modified),
            ("changed", .modified),
            ("unchanged", .modified)
        ]
    )
    func statusMapping(status: String, change: FileChange) {
        let entry = GitHubAPI.FileEntry(
            filename: "a.swift",
            status: status,
            previousFilename: nil,
            sha: "blob",
            patch: nil
        )

        #expect(GitHubPullRequest.changedFile(from: entry).change == change)
    }

    @Test("A rename and a copy carry the path they came from")
    func movesCarryTheirSource() {
        func entry(_ status: String, previous: String?) -> GitHubAPI.FileEntry {
            GitHubAPI.FileEntry(
                filename: "new.swift",
                status: status,
                previousFilename: previous,
                sha: "blob",
                patch: nil
            )
        }

        #expect(GitHubPullRequest.changedFile(from: entry("renamed", previous: "old.swift")).change
            == .renamed(from: "old.swift"))
        #expect(GitHubPullRequest.changedFile(from: entry("copied", previous: "old.swift")).change
            == .copied(from: "old.swift"))
        // A move the host did not name a source for is not a move this app can show as one.
        #expect(GitHubPullRequest.changedFile(from: entry("renamed", previous: nil)).change == .modified)
    }

    @Test("The synthetic header is what makes the host's patch parse at all")
    func theHeaderIsSynthesised() {
        let patch = """
        @@ -1,3 +1,3 @@
         one
        -two
        +TWO
         three
        """
        // Verified against api.github.com: the REST patch starts at `@@`, and the parser finds no
        // section without a `diff --git` line — the file would render as changing nothing.
        #expect(UnifiedDiff.parse(patch).isEmpty)

        let file = GitHubPullRequest.changedFile(
            from: GitHubAPI.FileEntry(
                filename: "a.swift",
                status: "modified",
                previousFilename: nil,
                sha: "blob",
                patch: patch
            )
        )

        #expect(file.hunks.count == 1)
        #expect(file.hunks.first?.header == "@@ -1,3 +1,3 @@")
        #expect(file.hunks.first?.lines.map(\.text) == ["one", "two", "TWO", "three"])
    }

    @Test("A rename carries the path it came from into the header the parser needs")
    func theHeaderNamesBothSidesOfAMove() {
        let entry = GitHubAPI.FileEntry(
            filename: "new.swift",
            status: "renamed",
            previousFilename: "old.swift",
            sha: "blob",
            patch: nil
        )

        // The old side is where the file came from, exactly as git prints it — a header naming the
        // new path twice would describe a move as an edit in place.
        #expect(GitHubPullRequest.header(of: entry) == "diff --git a/old.swift b/new.swift\n")
        #expect(GitHubPullRequest.header(of: GitHubAPI.FileEntry(
            filename: "a.swift",
            status: "modified",
            previousFilename: nil,
            sha: "blob",
            patch: nil
        )) == "diff --git a/a.swift b/a.swift\n")
    }

    @Test("A patch the host withheld is a claim about the answer, not about the file")
    func aWithheldPatchIsUnavailable() {
        let file = GitHubPullRequest.changedFile(
            from: GitHubAPI.FileEntry(
                filename: "logo.png",
                status: "modified",
                previousFilename: nil,
                sha: "blob",
                patch: nil
            )
        )

        #expect(file.diff == .unavailable)
        #expect(file.hunks.isEmpty)
    }

    @Test("A move with nothing in it changed no content — which is not the same as an answer withheld")
    func aPureMoveHasNoContentChanges() {
        func moved(_ status: String) -> ChangedFile {
            GitHubPullRequest.changedFile(
                from: GitHubAPI.FileEntry(
                    filename: "new.swift",
                    status: status,
                    previousFilename: "old.swift",
                    sha: "blob",
                    patch: nil
                )
            )
        }

        // The working tree renders a pure rename as "No content changes"; a pull request's has the
        // same nothing in it, and `.unavailable` would claim the host would not say.
        #expect(moved("renamed").diff == .text([]))
        #expect(moved("copied").diff == .text([]))
    }

    // MARK: - The list

    @Test("The files come back sorted by path, whatever order the host listed them in")
    func filesAreSortedByPath() async throws {
        let host = try pipelineHost(
            changedFiles: 3,
            files: ["z.swift", "a.swift", "m.swift"].map { GitHubFixtures.file($0, patch: patch) }
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        #expect(changes.files.map(\.path) == ["a.swift", "m.swift", "z.swift"])
        #expect(changes.notice == nil)
    }

    @Test("A list that stops short of the pull request's own count says so")
    func truncationIsAdmitted() async throws {
        let host = try pipelineHost(changedFiles: 700, files: [GitHubFixtures.file("a.swift", patch: patch)])

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        // One file listed of seven hundred changed: a review that showed this silently would let a
        // reviewer sign off on changes they were never shown.
        #expect(changes.notice == .truncated(shown: 1, total: 700))
    }

    @Test("Nothing reviewed yet: the whole pull request, and the reason for it")
    func noReviewYet() async throws {
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: patch)],
            lastReviewed: nil
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .sinceLastReview,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        #expect(changes.notice == .noReviewYet)
        #expect(changes.files.map(\.path) == ["a.swift"])
        // Fell back to the file list; there was no baseline to compare against.
        #expect(host.paths.contains(where: { $0.contains("/files") }))
        #expect(host.paths.contains(where: { $0.contains("/compare/") }) == false)
    }

    @Test("Since the last review: the comparison is what the list comes from")
    func sinceLastReviewComparesFromTheReview() async throws {
        let host = try pipelineHost(
            changedFiles: 3,
            files: [GitHubFixtures.file("everything.swift", patch: patch)],
            lastReviewed: "reviewedsha",
            compare: .json("{\"total_commits\": 2, \"files\": [\(GitHubFixtures.file("since.swift", patch: patch))]}")
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .sinceLastReview,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        #expect(changes.files.map(\.path) == ["since.swift"])
        #expect(changes.notice == nil)
        #expect(host.paths.contains(where: { $0.contains("/compare/reviewedsha...headsha") }))
    }

    @Test("A baseline the host no longer has falls back to the whole pull request, and says so")
    func aGarbageCollectedBaseline() async throws {
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: patch)],
            lastReviewed: "gonesha",
            compare: .failure(404, message: "No commit found for SHA: gonesha")
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .sinceLastReview,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        #expect(changes.notice == .incrementalUnavailable)
        #expect(changes.files.map(\.path) == ["a.swift"])
    }

    @Test("A comparison at the host's own cap is truncation, not an answer")
    func theComparisonCapIsTruncation() async throws {
        let capped = (1...300).map { GitHubFixtures.file("file\($0).swift", patch: patch) }
        let host = try pipelineHost(
            changedFiles: 400,
            files: [],
            lastReviewed: "reviewedsha",
            compare: .json("{\"total_commits\": 2, \"files\": [\(capped.joined(separator: ","))]}")
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .sinceLastReview,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        #expect(changes.notice == .truncated(shown: 300, total: 400))
    }

    // MARK: - What is already ticked

    @Test("A file GitHub holds as viewed arrives viewed, hunks and all")
    func viewedStamping() async throws {
        let host = try pipelineHost(
            changedFiles: 2,
            files: [
                GitHubFixtures.file("seen.swift", patch: patch),
                GitHubFixtures.file("unseen.swift", patch: patch)
            ],
            viewed: [(path: "seen.swift", state: "VIEWED"), (path: "unseen.swift", state: "UNVIEWED")]
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        let seen = try #require(changes.files.first)
        #expect(seen.path == "seen.swift")
        #expect(seen.isViewed)
        #expect(seen.hunks.map(\.isViewed) == [true])
        #expect(changes.files.last?.isViewed == false)
    }

    @Test("The session's hunk marks are overlaid on what the host says")
    func overlayMarksAreApplied() async throws {
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        await overlay.record(
            wholeHunks([0], of: hostFile("a.swift", patch: twoHunkPatch)),
            of: "a.swift",
            in: locator.webURL,
            at: "headsha",
            resolution: resolution(ofPatch: twoHunkPatch)
        )
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: twoHunkPatch)],
            // Explicitly unviewed on GitHub: a *partial* overlay over an unviewed file is the
            // in-app unmark-one-hunk state, and the read has to keep it.
            viewed: [(path: "a.swift", state: "UNVIEWED")]
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: overlay,
            cache: BlobCache()
        )

        // One of two hunks ticked: the file is not viewed, and the tick is where the reviewer put it.
        #expect(changes.files.first?.hunks.map(\.isViewed) == [true, false])
        #expect(changes.files.first?.isViewed == false)
    }

    @Test("A file unticked on github.com reads back unviewed, whatever the session holds")
    func anExternalUnviewOutranksAWholeFileOverlay() async throws {
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        // Every hunk marked here, so GitHub held the file viewed — and then the reviewer took the
        // tick off in the browser, which is what `UNVIEWED` at an unchanged head means.
        await overlay.record(
            wholeHunks([0, 1], of: hostFile("a.swift", patch: twoHunkPatch)),
            of: "a.swift",
            in: locator.webURL,
            at: "headsha",
            resolution: resolution(ofPatch: twoHunkPatch)
        )
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: twoHunkPatch)],
            viewed: [(path: "a.swift", state: "UNVIEWED")]
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: overlay,
            cache: BlobCache()
        )

        #expect(changes.files.first?.hunks.map(\.isViewed) == [false, false])
        #expect(changes.files.first?.isViewed == false)
        // And the entry is gone, so the next read does not have to decide it again.
        #expect(await overlay.marks(
            of: "a.swift",
            in: locator.webURL,
            at: "headsha",
            resolution: resolution(ofPatch: twoHunkPatch)
        ).isEmpty)
    }

    @Test("An overlay recorded over another number of hunks is stale, not something to reapply")
    func marksRecordedOverAnotherResolutionAreDropped() async throws {
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        // Recorded when a narrower context resolved the file into three hunks; ids are positional
        // and renumber when two of them merge (ADR-003), so hunk 0 of that resolution is not
        // hunk 0 of this one — reapplied, the tick would land on lines nobody read.
        await overlay.record(
            wholeHunks([0], of: hostFile("a.swift", patch: twoHunkPatch)),
            of: "a.swift",
            in: locator.webURL,
            at: "headsha",
            resolution: resolution(ofPatch: patch)
        )
        let host = try pipelineHost(changedFiles: 1, files: [GitHubFixtures.file("a.swift", patch: twoHunkPatch)])

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: overlay,
            cache: BlobCache()
        )

        #expect(changes.files.first?.hunks.map(\.isViewed) == [false, false])
    }

    @Test("An overlay recorded over another range's patch is stale, though head and hunk count match")
    func marksRecordedOverAnotherRangeAreDropped() async throws {
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        // A range flip answers a different patch at the *same* head, and two hunks either way, so
        // neither the head nor a count of hunks can tell the two resolutions apart (ADR-003).
        await overlay.record(
            wholeHunks([0], of: hostFile("a.swift", patch: twoHunkPatch)),
            of: "a.swift",
            in: locator.webURL,
            at: "headsha",
            resolution: resolution(ofPatch: twoHunkPatch)
        )
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: twoHunkPatchFurtherDown)]
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: overlay,
            cache: BlobCache()
        )

        // Reapplied, the tick would land on lines nobody read — over-reporting review coverage.
        #expect(changes.files.first?.hunks.map(\.isViewed) == [false, false])
    }

    @Test("A dismissed file the overlay holds whole loses that credit, as an unviewed one does")
    func dismissedClearsAWholeFileCredit() async throws {
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        await overlay.record(
            wholeHunks([0, 1], of: hostFile("a.swift", patch: twoHunkPatch)),
            of: "a.swift",
            in: locator.webURL,
            at: "headsha",
            resolution: resolution(ofPatch: twoHunkPatch)
        )
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: twoHunkPatch)],
            viewed: [(path: "a.swift", state: "DISMISSED")]
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: overlay,
            cache: BlobCache()
        )

        // A full credit the host does not hold ticked means the tick came off there, whichever of
        // the two unticked states it reports.
        #expect(changes.files.first?.hunks.map(\.isViewed) == [false, false])
        #expect(await overlay.marks(
            of: "a.swift",
            in: locator.webURL,
            at: "headsha",
            resolution: resolution(ofPatch: twoHunkPatch)
        ).isEmpty)
    }

    @Test("A hunk of a dismissed file stays marked when the mark was made at this head")
    func dismissedKeepsAPartialMarkAtTheCurrentHead() async throws {
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        // One hunk of two, so the file never flipped on GitHub and reads back `DISMISSED` from a
        // commit that landed before the mark — which the overlay's head key already answers.
        await overlay.record(
            wholeHunks([0], of: hostFile("a.swift", patch: twoHunkPatch)),
            of: "a.swift",
            in: locator.webURL,
            at: "headsha",
            resolution: resolution(ofPatch: twoHunkPatch)
        )
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: twoHunkPatch)],
            viewed: [(path: "a.swift", state: "DISMISSED")]
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: overlay,
            cache: BlobCache()
        )

        #expect(changes.files.first?.hunks.map(\.isViewed) == [true, false])
    }

    @Test("Marks recorded against another head do not survive into this one")
    func marksAgainstAnOldHeadAreDropped() async throws {
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        await overlay.record(
            wholeHunks([0], of: hostFile("a.swift", patch: twoHunkPatch)),
            of: "a.swift",
            in: locator.webURL,
            at: "oldsha",
            resolution: resolution(ofPatch: twoHunkPatch)
        )
        let host = try pipelineHost(changedFiles: 1, files: [GitHubFixtures.file("a.swift", patch: twoHunkPatch)])

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: overlay,
            cache: BlobCache()
        )

        #expect(changes.files.first?.hunks.map(\.isViewed) == [false, false])
    }

    // MARK: - Context

    @Test("The host's own three lines of context need no file at all")
    func theDefaultContextFetchesNoBlob() async throws {
        let host = try pipelineHost(changedFiles: 1, files: [GitHubFixtures.file("a.swift", patch: patch)])

        _ = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(3),
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        #expect(host.paths.contains(where: { $0.contains("/contents/") }) == false)
    }

    @Test("A wider context is spliced from the file at the pull request's head")
    func aWiderContextReadsTheBlob() async throws {
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: middlePatch)],
            blob: (1...20).map { $0 == 10 ? "line ten" : "line \($0)" }.joined(separator: "\n") + "\n"
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(5),
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        #expect(changes.files.first?.hunks.first?.header == "@@ -5,11 +5,11 @@")
        #expect(host.paths.contains(where: { $0.contains("/contents/a.swift?ref=headsha") }))
    }

    @Test("A deleted file is widened from the side it still exists on — the range's own baseline")
    func aDeletedFileWidensFromTheComparisonsBase() async throws {
        let removed = GitHubFixtures.file("gone.swift", status: "removed", patch: middlePatch)
        let host = try pipelineHost(
            changedFiles: 1,
            files: [],
            lastReviewed: "reviewedsha",
            compare: .json("{\"total_commits\": 2, \"files\": [\(removed)]}"),
            blob: (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
        )

        _ = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(5),
            range: .sinceLastReview,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        // The pull request's base may still have the file at its pre-deletion content — or not have
        // it at all; the commit the comparison ran from is the one the patch's old side is measured
        // against.
        #expect(host.paths.contains(where: { $0.contains("/contents/gone.swift?ref=reviewedsha") }))
    }

    @Test("A file whose content the host will not hand over keeps the context it came with")
    func anUnreadableBlobDegradesToTheHostsPatch() async throws {
        let host = try pipelineHost(
            changedFiles: 1,
            files: [GitHubFixtures.file("a.swift", patch: middlePatch)],
            blob: nil
        )

        let changes = try await GitHubPullRequest.changeSet(
            from: host.api,
            context: .lines(5),
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )

        // The wider context is lost; the review is not.
        #expect(changes.files.first?.hunks.first?.header == "@@ -7,7 +7,7 @@")
    }

    // MARK: - Fixtures

    private var patch: String {
        """
        @@ -1,3 +1,3 @@
         one
        -two
        +TWO
         three
        """
    }

    private var twoHunkPatch: String {
        """
        @@ -1,3 +1,3 @@
         one
        -two
        +TWO
         three
        @@ -20,3 +20,3 @@
         twenty
        -twentyone
        +TWENTYONE
         twentytwo
        """
    }

    /// `twoHunkPatch`'s shape at other line numbers — the same head and the same two hunks, changing
    /// somewhere else entirely, which is what a range flip answers with.
    private var twoHunkPatchFurtherDown: String {
        """
        @@ -50,3 +50,3 @@
         fifty
        -fiftyone
        +FIFTYONE
         fiftytwo
        @@ -70,3 +70,3 @@
         seventy
        -seventyone
        +SEVENTYONE
         seventytwo
        """
    }

    /// A one-line change at line 10 of a twenty-line file, at the three lines of context GitHub sends.
    private var middlePatch: String {
        """
        @@ -7,7 +7,7 @@
         line 7
         line 8
         line 9
        -line 10
        +line ten
         line 11
         line 12
         line 13
        """
    }

    /// The whole read, scripted: the pull request, the file list or the comparison, the viewed states
    /// and — only where a wider context asks for it — the file itself.
    @Test("Widening resolves the files together, not one download after another")
    func wideningRunsFilesTogether() async throws {
        // More files than the width, so the group has to refill as tasks finish rather than
        // simply starting everything at once.
        let count = GitHubPullRequest.resolvingWidth * 2
        let gate = PageGate(expecting: GitHubPullRequest.resolvingWidth)
        let entries = (1...count).map { GitHubFixtures.file("f\($0).swift", patch: patch) }
        let host = try gitHubHost { call in
            if call.path.contains("/files") { return .json(GitHubFixtures.list(entries)) }
            if call.path.contains("/graphql") {
                return call.body.contains("viewerViewedState")
                    ? .graphQL(GitHubFixtures.viewedStates([]))
                    : .graphQL(GitHubFixtures.node(lastReviewed: nil))
            }
            return .json(GitHubFixtures.pullRequest(changedFiles: count))
        }
        // The blob fetch is what a widened context costs per file, so that is where the
        // rendezvous sits: a serial resolve never gets a second file to the gate.
        let api = GitHubAPI(locator: host.api.locator, token: "scripted-token") { request in
            if request.url?.path().contains("/contents/") == true {
                await gate.arriveAndWait()
            }
            return try await host.api.fetch(request)
        }

        let watchdog = Task { await gate.releaseAfterGivingUp() }
        let changes = try await GitHubPullRequest.changeSet(
            from: api,
            // Anything but the host's own three lines, which is the one context needing no blob.
            context: .lines(6),
            range: .all,
            overlay: MarkOverlay(),
            cache: BlobCache()
        )
        watchdog.cancel()

        #expect(await gate.everyoneArrived, "the files were resolved one download at a time")
        #expect(changes.files.count == count)
    }

    private func pipelineHost(
        changedFiles: Int,
        files: [String],
        lastReviewed: String? = nil,
        compare: GitHubAnswer? = nil,
        viewed: [(path: String, state: String)] = [],
        blob: String? = nil
    ) throws -> GitHubHost {
        try gitHubHost { call in
            if call.path.contains("/compare/") {
                return compare ?? .failure(404, message: "No commit found")
            }
            if call.path.contains("/files") {
                // One page: every scripted list here is shorter than the host's page size.
                return .json(GitHubFixtures.list(files))
            }
            if call.path.contains("/contents/") {
                guard let blob else { return .failure(404, message: "Not Found") }
                return .json(blob)
            }
            if call.path.contains("/graphql") {
                return call.body.contains("viewerViewedState")
                    ? .graphQL(GitHubFixtures.viewedStates(viewed))
                    : .graphQL(GitHubFixtures.node(lastReviewed: lastReviewed))
            }
            return .json(GitHubFixtures.pullRequest(changedFiles: changedFiles))
        }
    }
}
