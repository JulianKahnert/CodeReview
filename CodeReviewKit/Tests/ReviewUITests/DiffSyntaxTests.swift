import Models
import Testing

@testable import ReviewUI

/// The two-stream pass, on its own rather than through a whole `ReviewFeature.State`: a hunk's old
/// side and new side are two versions of one file, and lexing them together — or letting one side's
/// answer stand where the other has none — is how a diff gets coloured for a file that never
/// existed.
@Suite("Diff syntax")
struct DiffSyntaxTests {
    @Test("A removed and an added line are lexed on their own side's stream")
    func eachSideIsLexedAlone() {
        // Interleaved, the removed `/*` would open a comment that swallows the added line below it.
        let runs = DiffSyntax.runs(of: hunk([
            .context(0, old: 1, new: 1, "let a = 1"),
            .removal(1, old: 2, "/* gone */"),
            .addition(2, new: 2, "let b = 2"),
            .context(3, old: 3, new: 3, "let c = 3")
        ]), language: .swift)

        #expect(runs[1]?.map(\.kind) == [.comment])
        #expect(runs[2]?.map(\.kind) == [.keyword, .number])
    }

    /// The rule: a context line takes the **new** side's runs, because the
    /// post-image is what is being judged. The old side paints this context line as comment; only
    /// clearing on the new side's pass, rather than merely overwriting, gets it right.
    @Test("A construct only the removed lines opened does not colour the context after it")
    func theNewSideClearsWhatTheOldSidePainted() {
        let runs = DiffSyntax.runs(of: hunk([
            .context(0, old: 1, new: 1, "func a() {"),
            .removal(1, old: 2, "/*"),
            .context(2, old: 3, new: 2, "    plainWords here"),
            .removal(3, old: 4, "*/"),
            .context(4, old: 5, new: 3, "}")
        ]), language: .swift)

        #expect(runs[2] == nil)
        #expect(runs[1]?.map(\.kind) == [.comment])
    }

    @Test("A run that spans the joining newline is clipped onto both lines, not dropped")
    func aRunAcrossTheJoinIsClipped() {
        let runs = DiffSyntax.runs(of: hunk([
            .context(0, old: 1, new: 1, "/* opens here"),
            .context(1, old: 2, new: 2, "   and closes here */"),
            .context(2, old: 3, new: 3, "let after = 1")
        ]), language: .swift)

        #expect(runs[0]?.map(\.kind) == [.comment])
        #expect(runs[1]?.map(\.kind) == [.comment])
        // Rebased onto each line's own offsets, so neither carries the other's.
        #expect(runs[0]?.first?.range == 0..<13)
        #expect(runs[1]?.first?.range == 0..<21)
        #expect(runs[2]?.map(\.kind) == [.keyword, .number])
    }

    @Test("git's no-newline marker is not source, so it is lexed on neither side")
    func theNoNewlineMarkerIsNotLexed() {
        let runs = DiffSyntax.runs(of: hunk([
            .removal(0, old: 1, "let a = 1"),
            .noNewline(1),
            .addition(2, new: 1, "let a = 2")
        ]), language: .swift)

        #expect(runs[1] == nil)
        #expect(runs[0]?.map(\.kind) == [.keyword, .number])
        #expect(runs[2]?.map(\.kind) == [.keyword, .number])
    }

    @Test("A hunk with no line on one side still colours the other")
    func aOneSidedHunkStillColours() {
        let runs = DiffSyntax.runs(of: hunk([
            .addition(0, new: 1, "import Foundation"),
            .addition(1, new: 2, "let x = 1")
        ]), language: .swift)

        #expect(runs[0]?.map(\.kind) == [.keyword, .type])
        #expect(runs[1]?.map(\.kind) == [.keyword, .number])
    }

    @Test("A language with no lexer gets no runs at all")
    func onlySwiftIsLexed() {
        let lines: [DiffLine] = [.addition(0, new: 1, "let x = 1")]

        #expect(DiffSyntax.runs(of: hunk(lines), language: .plain).isEmpty)
        #expect(DiffSyntax.runs(inBuffer: "let x = 1", language: .plain).isEmpty)
        #expect(DiffSyntax.runs(inBuffer: "let x = 1", language: .swift).isEmpty == false)
    }

    /// The buffer is one hunk's new side already (ADR-010), so it is lexed whole — and seeded,
    /// which is what colours a session opened on a hunk that starts inside a literal.
    @Test("The insert buffer is seeded the same way a hunk's stream is")
    func theBufferIsSeededToo() {
        let runs = DiffSyntax.runs(inBuffer: "  still inside\n  \"\"\"\nlet after = 1", language: .swift)

        #expect(runs.first?.kind == .string)
        #expect(runs.contains { $0.kind == .keyword })
    }

    private func hunk(_ lines: [DiffLine]) -> DiffHunk {
        DiffHunk(
            id: 0,
            oldStart: 1,
            oldCount: lines.count { $0.oldNumber != nil },
            newStart: 1,
            newCount: lines.count { $0.newNumber != nil },
            heading: "",
            lines: lines
        )
    }
}
