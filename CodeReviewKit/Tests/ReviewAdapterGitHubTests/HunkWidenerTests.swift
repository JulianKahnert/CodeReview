import Models
import Testing

@testable import ReviewAdapterGitHub

/// The arithmetic that lets a pull request answer a context the host does not offer. Every
/// expectation here is what `git diff -U<n>` prints for the same file and the same change — the
/// point of the widener is to be indistinguishable from it.
@Suite("Hunk widener")
struct HunkWidenerTests {
    @Test("Widening splices the file's own lines around the change and renumbers both sides")
    func wideningAddsContext() throws {
        let widened = HunkWidener.widened(oneChange, in: thirtyLines, context: 5)

        #expect(widened.count == 1)
        let hunk = try #require(widened.first)
        // `git diff -U5` of a one-line change at line 10: five lines either side.
        #expect(hunk.header == "@@ -5,11 +5,11 @@")
        #expect(hunk.lines.first?.text == "line 5")
        #expect(hunk.lines.last?.text == "line 15")
        #expect(hunk.lines.count(where: { $0.kind == .context }) == 10)
        // The heading git put on the hunk is a fact about the change, not about the context.
        #expect(hunk.heading == "func widen()")
    }

    @Test("Widening to the context the host already gave changes nothing")
    func wideningToThreeIsIdempotent() {
        let widened = HunkWidener.widened(oneChange, in: thirtyLines, context: 3)

        #expect(widened == oneChange)
    }

    @Test("Narrowing below the host's context cuts the change back out of it")
    func narrowingRemovesContext() {
        let widened = HunkWidener.widened(oneChange, in: thirtyLines, context: 1)

        #expect(widened.count == 1)
        #expect(widened.first?.header == "@@ -9,3 +9,3 @@")
        #expect(widened.first?.lines.map(\.text) == ["line 9", "line 10", "line ten", "line 11"])
    }

    @Test("Two changes whose widened contexts meet become one hunk, ids renumbered")
    func touchingContextsMerge() {
        let twoChanges = hunks(
            of: """
            @@ -7,7 +7,7 @@ first
             line 7
             line 8
             line 9
            -line 10
            +line ten
             line 11
             line 12
             line 13
            @@ -16,7 +16,7 @@ second
             line 16
             line 17
             line 18
            -line 19
            +line nineteen
             line 20
             line 21
             line 22

            """
        )
        #expect(twoChanges.count == 2)
        let blob = BlobText(
            (1...30)
                .map { line in
                    switch line {
                    case 10: "line ten"
                    case 19: "line nineteen"
                    default: "line \(line)"
                    }
                }
                .joined(separator: "\n") + "\n"
        )

        let widened = HunkWidener.widened(twoChanges, in: blob, context: 5)

        // Eight unchanged lines between the two changes, and 2×5 of context would cover them: git
        // merges exactly there, and the second heading goes with the hunk that lost its header.
        #expect(widened.count == 1)
        #expect(widened.map(\.id) == [0])
        #expect(widened.first?.header == "@@ -5,20 +5,20 @@")
        #expect(widened.first?.heading == "first")
        // Still two changes, and the lines between them are context rather than a claimed gap.
        #expect(widened.first?.lines.compactMap { $0.kind == .removal ? $0.text : nil } == ["line 10", "line 19"])
        #expect(widened.first?.lines.count(where: { $0.kind == .context }) == 18)
    }

    @Test("The whole file is one hunk from its first line to its last")
    func fullContextCoversTheFile() {
        let widened = HunkWidener.widened(oneChange, in: thirtyLines, context: DiffContext.full.lines)

        #expect(widened.count == 1)
        #expect(widened.first?.header == "@@ -1,30 +1,30 @@")
        #expect(widened.first?.lines.first?.text == "line 1")
        #expect(widened.first?.lines.last?.text == "line 30")
    }

    @Test("A hunk that reaches an unterminated end of file gains git's own marker")
    func theNoNewlineMarkerIsAppended() {
        let blob = BlobText("line 1\nline 2\nline 3\nline four\nline 5\nline 6\nline 7\nline 8\nline 9\nline 10")
        let change = hunks(
            of: """
            @@ -1,7 +1,7 @@
             line 1
             line 2
             line 3
            -line 4
            +line four
             line 5
             line 6
             line 7

            """
        )
        // The host's own hunk stops short of the end, so it carries no marker.
        #expect(change.first?.lines.contains(where: { $0.kind == .noNewline }) == false)

        let widened = HunkWidener.widened(change, in: blob, context: 6)

        #expect(widened.first?.lines.last?.kind == .noNewline)
        #expect(widened.first?.lines.last?.text == " No newline at end of file")
        // The marker is not a line of the file: it counts on neither side.
        #expect(widened.first?.header == "@@ -1,10 +1,10 @@")
    }

    @Test("A marker the host already wrote is not doubled")
    func anExistingMarkerIsKept() {
        let blob = BlobText("line 1\nline 2\nline 3\nline four")
        let change = hunks(
            of: """
            @@ -1,4 +1,4 @@
             line 1
             line 2
             line 3
            -line 4
            \\ No newline at end of file
            +line four
            \\ No newline at end of file

            """
        )

        let widened = HunkWidener.widened(change, in: blob, context: 5)

        #expect(widened.first?.lines.count(where: { $0.kind == .noNewline }) == 2)
        #expect(widened.first?.header == "@@ -1,4 +1,4 @@")
    }

    @Test("A CRLF file keeps its carriage returns as content")
    func carriageReturnsSurvive() {
        let blob = BlobText("first\r\nSECOND\r\nthird\r\nfourth\r\n")
        #expect(blob.lines == ["first\r", "SECOND\r", "third\r", "fourth\r"])
        #expect(blob.hasTrailingNewline)

        let change = hunks(
            of: """
            @@ -2,1 +2,1 @@
            -second\r
            +SECOND\r

            """
        )
        let widened = HunkWidener.widened(change, in: blob, context: 2)

        #expect(widened.first?.header == "@@ -1,4 +1,4 @@")
        #expect(widened.first?.lines.map(\.text) == ["first\r", "second\r", "SECOND\r", "third\r", "fourth\r"])
    }

    @Test("A deleted file widens from the side it still exists on")
    func aDeletionWidensFromTheBase() {
        let base = BlobText("line 1\nline 2\nline 3\n")
        let deletion = hunks(
            of: """
            @@ -1,3 +0,0 @@
            -line 1
            -line 2
            -line 3

            """
        )

        let widened = HunkWidener.widened(deletion, in: base, context: 8, indexing: .old)

        // Nothing of the file is left unchanged, so there is no context to add at any size — and
        // the empty new side keeps git's "after line 0" spelling.
        #expect(widened == deletion)
        #expect(widened.first?.header == "@@ -1,3 +0,0 @@")
    }

    @Test("An insertion at the top of a file keeps git's empty-side numbering")
    func anInsertionAtTheTop() {
        let blob = BlobText("new a\nnew b\nline 1\nline 2\nline 3\n")
        let insertion = hunks(
            of: """
            @@ -1,3 +1,5 @@
            +new a
            +new b
             line 1
             line 2
             line 3

            """
        )

        let narrowed = HunkWidener.widened(insertion, in: blob, context: 1)

        #expect(narrowed.first?.header == "@@ -1,1 +1,3 @@")
        #expect(narrowed.first?.lines.map(\.kind) == [.addition, .addition, .context])
    }

    @Test("A deletion's empty new side is numbered by the line it follows")
    func aDeletionInTheMiddle() {
        let blob = BlobText("line 1\nline 2\nline 6\nline 7\n")
        let deletion = hunks(
            of: """
            @@ -1,7 +1,4 @@
             line 1
             line 2
            -line 3
            -line 4
            -line 5
             line 6
             line 7

            """
        )

        let narrowed = HunkWidener.widened(deletion, in: blob, context: 0)

        // `git diff -U0` writes the new side as the position after line 2.
        #expect(narrowed.first?.header == "@@ -3,3 +2,0 @@")
        #expect(narrowed.first?.lines.map(\.kind) == [.removal, .removal, .removal])
    }

    @Test("A blob that does not match the patch is left alone rather than spliced into it")
    func aMovedHeadDegradesToTheHostsPatch() {
        let moved = BlobText((1...30).map { "different \($0)" }.joined(separator: "\n") + "\n")

        #expect(HunkWidener.widened(oneChange, in: moved, context: 5) == oneChange)
    }

    // MARK: - Fixtures

    /// A thirty-line file whose tenth line was rewritten — the head content, which is the side a
    /// widened hunk is spliced from.
    private var thirtyLines: BlobText {
        BlobText(
            (1...30).map { $0 == 10 ? "line ten" : "line \($0)" }.joined(separator: "\n") + "\n"
        )
    }

    private var oneChange: [DiffHunk] {
        hunks(
            of: """
            @@ -7,7 +7,7 @@ func widen()
             line 7
             line 8
             line 9
            -line 10
            +line ten
             line 11
             line 12
             line 13

            """
        )
    }

    /// The host's patch as the client feeds it to the parser: the `diff --git` line the REST answer
    /// does not carry, then the patch text verbatim.
    private func hunks(of patch: String) -> [DiffHunk] {
        guard case let .text(hunks) = UnifiedDiff.combine(
            UnifiedDiff.parse("diff --git a/file.swift b/file.swift\n" + patch)
        ) else { return [] }
        return hunks
    }
}
