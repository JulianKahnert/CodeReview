import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterGitHub

/// The mark, where the store holds files and the atom is the change line (ADR-009): what goes to
/// GitHub, what stays in the session, and what happens when the host says no.
@Suite("GitHub marks")
struct GitHubMarksTests {
    @Test("Ticking the last hunk of a file is what flips the file on GitHub", .tags(.pullRequestMarks))
    func theLastHunkFlipsTheFile() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        let file = twoHunkFile
        await overlay.record(
            wholeHunks([0], of: file),
            of: file.path,
            in: locator.webURL,
            at: "headsha",
            resolution: MarkOverlay.Resolution(of: file)
        )

        try await GitHubPullRequest.setViewed(
            .hunk(file, try #require(file.hunks.last)),
            true,
            from: host.api,
            overlay: overlay
        )

        let mutation = try #require(host.calls.value.last)
        #expect(mutation.names(" markFileAsViewed("))
        // The path travels as a variable, never spliced into the query text.
        #expect(mutation.body.contains("\"path\":\"a.swift\""))
        #expect(await marks(overlay, of: file, in: locator.webURL) == wholeHunks([0, 1], of: file))
    }

    @Test("Ticking a hunk that is not the last one is the session's business alone")
    func anEarlierHunkStaysLocal() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        let file = twoHunkFile

        try await GitHubPullRequest.setViewed(
            .hunk(file, try #require(file.hunks.first)),
            true,
            from: host.api,
            overlay: overlay
        )

        // Half a file is not a viewed file, and GitHub has no way to say "half".
        #expect(host.calls.value.contains(where: { $0.names("FileAsViewed(") }) == false)
        #expect(await marks(overlay, of: file, in: locator.webURL) == wholeHunks([0], of: file))
    }

    @Test("A refused mutation leaves the mark unflipped and says why")
    func aRefusalRollsTheOverlayBack() async throws {
        let host = try markHost(refusing: "Resource not accessible by personal access token")
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        let file = twoHunkFile
        await overlay.record(
            wholeHunks([0], of: file),
            of: file.path,
            in: locator.webURL,
            at: "headsha",
            resolution: MarkOverlay.Resolution(of: file)
        )

        await #expect(
            throws: ReviewError.markRefused(
                path: "a.swift",
                reason: "Resource not accessible by personal access token"
            )
        ) {
            try await GitHubPullRequest.setViewed(
                .hunk(file, try #require(file.hunks.last)),
                true,
                from: host.api,
                overlay: overlay
            )
        }

        // Rolled back to exactly what was recorded before the press: the checkbox must not claim what
        // the host does not hold (ADR-009).
        #expect(await marks(overlay, of: file, in: locator.webURL) == wholeHunks([0], of: file))
    }

    @Test("Unticking one hunk of a viewed file keeps the credit for the others")
    func untickingKeepsTheOtherHunks() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        // As a read would hand it over: GitHub holds the whole file as viewed.
        var file = twoHunkFile
        file.setViewed(true)

        try await GitHubPullRequest.setViewed(
            .hunk(file, try #require(file.hunks.first)),
            false,
            from: host.api,
            overlay: overlay
        )

        #expect(host.calls.value.contains(where: { $0.names("unmarkFileAsViewed(") }))
        // The reviewer did look at the second hunk, and that survives the unmark.
        #expect(await marks(overlay, of: file, in: locator.webURL) == wholeHunks([1], of: file))
    }

    @Test("A file with no hunks to address is marked whole")
    func aHunklessFileMarksWhole() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let withheld = GitHubPullRequest.changedFile(
            from: GitHubAPI.FileEntry(
                filename: "logo.png",
                status: "modified",
                previousFilename: nil,
                sha: "blob",
                patch: nil
            )
        )

        try await GitHubPullRequest.setViewed(
            .hunk(withheld, DiffHunk(id: 0, oldStart: 0, oldCount: 0, newStart: 0, newCount: 0, heading: "", lines: [])),
            true,
            from: host.api,
            overlay: overlay
        )

        // No region to name, so the file flag *is* the mark (ADR-009).
        #expect(host.calls.value.contains(where: { $0.names(" markFileAsViewed(") }))
    }

    @Test("A whole-file mark is all or nothing, in the session as much as on the host")
    func aFileTargetIsAllOrNothing() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        let file = twoHunkFile

        try await GitHubPullRequest.setViewed(.file(file), true, from: host.api, overlay: overlay)
        #expect(await marks(overlay, of: file, in: locator.webURL) == wholeHunks([0, 1], of: file))

        try await GitHubPullRequest.setViewed(.file(file), false, from: host.api, overlay: overlay)
        #expect(await marks(overlay, of: file, in: locator.webURL).isEmpty)
        #expect(host.calls.value.contains(where: { $0.names("unmarkFileAsViewed(") }))
    }

    // MARK: - Marks finer than a hunk

    @Test("Marking some of a hunk's lines tells GitHub nothing at all", .tags(.pullRequestMarks, .lineStaging))
    func aPartialLineMarkNeverTicksTheFile() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        let file = twoHunkFile
        let hunk = try #require(file.hunks.first)
        // One of the hunk's two change lines: a removal without its addition is as partial as it
        // gets, and the file has a second hunk nobody has looked at.
        let one = try #require(hunk.changeLineIDs.first)

        try await GitHubPullRequest.setViewed(.lines(file, hunk, [one]), true, from: host.api, overlay: overlay)

        // GitHub's Viewed state is per file, so ticking it here would claim the reviewer had read
        // a file they have read two lines of — the one failure a review tool cannot have.
        #expect(host.calls.value.allSatisfy { !$0.names(" markFileAsViewed(") })
        // The credit still has to land *somewhere*, or the next read takes the mark back off the
        // screen — the overlay is exactly the store for what GitHub cannot hold (ADR-009).
        #expect(await marks(overlay, of: file, in: locator.webURL) == [hunk.id: [one]])
    }

    @Test("Marking one run of a multi-run hunk tells GitHub nothing either", .tags(.pullRequestMarks, .runSeam))
    func aPartialRunMarkNeverTicksTheFile() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        let file = splitHunkFile
        let hunk = try #require(file.hunks.first)
        try #require(hunk.changeRuns.count == 2, "the fixture has to hold two runs for this to mean anything")

        try await GitHubPullRequest.setViewed(.run(file, hunk, 0), true, from: host.api, overlay: overlay)

        #expect(host.calls.value.allSatisfy { !$0.names(" markFileAsViewed(") })
        let credited = Set(hunk.changeLineIDs(in: hunk.changeRuns[0]))
        #expect(await marks(overlay, of: file, in: locator.webURL) == [hunk.id: credited])
    }

    @Test("A line selection covering every change line is the whole hunk", .tags(.pullRequestMarks, .lineStaging))
    func coveringEveryChangeLineIsAWholeHunkMark() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        let file = twoHunkFile
        let hunk = try #require(file.hunks.last)
        await overlay.record(
            wholeHunks([0], of: file),
            of: file.path,
            in: locator.webURL,
            at: "headsha",
            resolution: MarkOverlay.Resolution(of: file)
        )

        // Every change line of the last hunk, so nothing of it is left unread — which is exactly
        // what ticking the hunk means, however the reviewer got there.
        try await GitHubPullRequest.setViewed(
            .lines(file, hunk, Set(hunk.changeLineIDs)),
            true,
            from: host.api,
            overlay: overlay
        )

        #expect(try #require(host.calls.value.last).names(" markFileAsViewed("))
        #expect(await marks(overlay, of: file, in: locator.webURL) == wholeHunks([0, 1], of: file))
    }

    @Test("Taking lines back un-ticks a file GitHub holds as viewed", .tags(.pullRequestMarks, .lineStaging))
    func clearingLinesUnticksTheFile() async throws {
        let host = try markHost()
        let overlay = MarkOverlay()
        let locator = try gitHubLocator()
        var file = twoHunkFile
        file.setViewed(true)
        let hunk = try #require(file.hunks.first)
        let one = try #require(hunk.changeLineIDs.first)

        try await GitHubPullRequest.setViewed(.lines(file, hunk, [one]), false, from: host.api, overlay: overlay)

        // Never rounded up, always rounded down: the reviewer has taken part of a hunk back, so
        // the file is no longer viewed whole and the host has to hear it.
        #expect(try #require(host.calls.value.last).names(" unmarkFileAsViewed("))
        // Everything but the one line the reviewer took back keeps its credit: rounded down to the
        // line, which is as far down as a mark reaches (ADR-009).
        var expected = wholeHunks([0, 1], of: file)
        expected[hunk.id]?.remove(one)
        #expect(await marks(overlay, of: file, in: locator.webURL) == expected)
    }

    // MARK: - Fixtures

    /// The overlay's credit for `file`, at the head and the resolution every case here records
    /// against.
    private func marks(
        _ overlay: MarkOverlay,
        of file: ChangedFile,
        in pullRequest: URL
    ) async -> [DiffHunk.ID: Set<DiffLine.ID>] {
        await overlay.marks(
            of: file.path,
            in: pullRequest,
            at: "headsha",
            resolution: MarkOverlay.Resolution(of: file)
        )
    }

    /// One hunk cut into two change runs by an unchanged line — the shape a run `Space`
    /// addresses one piece of (ADR-009).
    private var splitHunkFile: ChangedFile {
        GitHubPullRequest.changedFile(
            from: GitHubAPI.FileEntry(
                filename: "a.swift",
                status: "modified",
                previousFilename: nil,
                sha: "blobsha",
                patch: """
                @@ -1,6 +1,6 @@
                 one
                -two
                +TWO
                 three
                -four
                +FOUR
                 five
                """
            )
        )
    }

    private var twoHunkFile: ChangedFile {
        GitHubPullRequest.changedFile(
            from: GitHubAPI.FileEntry(
                filename: "a.swift",
                status: "modified",
                previousFilename: nil,
                sha: "blobsha",
                patch: """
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
            )
        )
    }

    private func markHost(refusing message: String? = nil) throws -> GitHubHost {
        try gitHubHost { call in
            guard call.path.contains("/graphql") else { return .json(GitHubFixtures.pullRequest()) }
            if let message { return .graphQLError(message) }
            return .graphQL("{\"clientMutationId\": null}")
        }
    }
}
