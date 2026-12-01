import Models
import Testing

@testable import ReviewUI

/// The run partition the mark atom hangs everything on (ADR-009): where a hunk's unchanged lines
/// cut it, and the four numbers each piece owns. Hunks come through the real parser, so the
/// line numbering is git's own rather than a fixture's idea of it.
@Suite("Change runs", .tags(.runSeam))
struct DiffHunkChangeRunsTests {
    @Test("Interior context lines cut a hunk into its runs")
    func interiorContextCutsAHunkIntoRuns() throws {
        let hunk = try hunk(of: """
        @@ -10,7 +10,7 @@ func load()
         ten
        -eleven
        +ELEVEN
         twelve
         thirteen
        -fourteen
        +FOURTEEN
         sixteen
        """)
        let runs = hunk.changeRuns
        try #require(runs.count == 2)
        #expect(runs[0].lineIndices == 1..<3)
        #expect(runs[0].oldStart == 11 && runs[0].oldCount == 1)
        #expect(runs[0].newStart == 11 && runs[0].newCount == 1)
        #expect(runs[0].anchorLine == 11)
        #expect(runs[1].lineIndices == 5..<7)
        #expect(runs[1].oldStart == 14 && runs[1].oldCount == 1)
        #expect(runs[1].newStart == 14 && runs[1].newCount == 1)
        #expect(runs[1].anchorLine == 14)
    }

    @Test("A removal block directly followed by additions is one run")
    func adjacentRemovalAndAdditionBlocksAreOneRun() throws {
        // Nothing unchanged separates them — git add -p's `s` cannot cut here either.
        let hunk = try hunk(of: """
        @@ -1,5 +1,5 @@
         one
        -two
        -three
        +TWO
        +THREE
         four
        """)
        let runs = hunk.changeRuns
        try #require(runs.count == 1)
        #expect(runs[0].lineIndices == 1..<5)
        #expect(runs[0].oldStart == 2 && runs[0].oldCount == 2)
        #expect(runs[0].newStart == 2 && runs[0].newCount == 2)
        #expect(runs[0].anchorLine == 2)
        // The single-run hunk is what makes `s` a silent no-op, and its anchor is the hunk's.
        #expect(runs[0].anchorLine == hunk.anchorLine)
    }

    @Test("A pure-removal run names the gap after the preceding new-side line")
    func aPureRemovalRunNamesTheGapAfterItsPredecessor() throws {
        let hunk = try hunk(of: """
        @@ -1,4 +1,3 @@
         one
        -two
         three
         four
        """)
        let runs = hunk.changeRuns
        try #require(runs.count == 1)
        // git's own -U0 fragment here would read `@@ -2,1 +1,0 @@`.
        #expect(runs[0].oldStart == 2 && runs[0].oldCount == 1)
        #expect(runs[0].newStart == 1 && runs[0].newCount == 0)
        #expect(IndexSplice.worktreeRegion(of: runs[0]) == 1..<1)
        #expect(IndexSplice.baseRegion(of: runs[0]) == 1..<2)
    }

    @Test("A run opening the hunk reads its position off the header, convention and all")
    func aRunOpeningTheHunkFallsBackToTheHeader() throws {
        // A removal run with no line before it: the gap it names is before the hunk's first
        // new-side line — newStart − 1, because a non-zero header count names a first line,
        // not a position. git's -U0 fragments: `@@ -5,1 +4,0 @@` and `@@ -7,0 +7,1 @@`.
        let hunk = try hunk(of: """
        @@ -5,4 +5,4 @@
        -five
         six
         seven
        +seven-and-a-half
         eight
        """)
        let runs = hunk.changeRuns
        try #require(runs.count == 2)
        #expect(runs[0].oldStart == 5 && runs[0].oldCount == 1)
        #expect(runs[0].newStart == 4 && runs[0].newCount == 0)
        #expect(IndexSplice.worktreeRegion(of: runs[0]) == 4..<4)
        #expect(runs[0].anchorLine == 5)
        #expect(runs[1].oldStart == 7 && runs[1].oldCount == 0)
        #expect(runs[1].newStart == 7 && runs[1].newCount == 1)
        #expect(IndexSplice.baseRegion(of: runs[1]) == 7..<7)
        #expect(runs[1].anchorLine == 7)
    }

    @Test("A pure-deletion hunk's one run matches the hunk's own regions")
    func aPureDeletionHunksRunMatchesTheHunk() throws {
        // Here the header itself names a position (`+4,0` is the gap after new-side line 4),
        // so the fallback must take it raw rather than subtracting one.
        let hunk = try hunk(of: """
        @@ -5,2 +4,0 @@
        -five
        -six
        """)
        let runs = hunk.changeRuns
        try #require(runs.count == 1)
        #expect(runs[0].newStart == 4 && runs[0].newCount == 0)
        #expect(IndexSplice.worktreeRegion(of: runs[0]) == IndexSplice.worktreeRegion(of: hunk))
        #expect(IndexSplice.baseRegion(of: runs[0]) == IndexSplice.baseRegion(of: hunk))
    }

    @Test("A no-newline marker rides with its run and never cuts one")
    func aNoNewlineMarkerRidesWithItsRun() throws {
        let hunk = try hunk(of: """
        @@ -1,2 +1,2 @@
         one
        -two
        +TWO
        \\ No newline at end of file
        """)
        let runs = hunk.changeRuns
        try #require(runs.count == 1)
        // The marker is part of the run's rows — it renders with them — but counts on
        // neither side.
        #expect(runs[0].lineIndices == 1..<4)
        #expect(runs[0].oldCount == 1 && runs[0].newCount == 1)
    }

    @Test("A no-newline marker after a context line belongs to no run")
    func aNoNewlineMarkerAfterContextBelongsToNoRun() throws {
        let hunk = try hunk(of: """
        @@ -1,3 +1,3 @@
        -one
        +ONE
         two
         three
        \\ No newline at end of file
        """)
        let runs = hunk.changeRuns
        try #require(runs.count == 1)
        #expect(runs[0].lineIndices == 0..<2)
    }

    /// The first text hunk of a parsed patch — every case here is a one-file, one-hunk diff.
    private func hunk(
        of body: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> DiffHunk {
        let patch = """
        diff --git a/file b/file
        --- a/file
        +++ b/file
        \(body)
        """
        let parsed = UnifiedDiff.parse(patch)
        let first = try #require(parsed.first, sourceLocation: sourceLocation)
        guard case let .text(hunks) = UnifiedDiff.combine([first]) else {
            Issue.record("not a text diff", sourceLocation: sourceLocation)
            throw ParseFailure()
        }
        return try #require(hunks.first, sourceLocation: sourceLocation)
    }

    private struct ParseFailure: Error {}
}
