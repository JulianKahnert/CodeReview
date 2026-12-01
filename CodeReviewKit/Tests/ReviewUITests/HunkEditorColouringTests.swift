import SourceLexing
import SwiftUI
import Testing

@testable import ReviewUI

/// Insert mode colours the buffer by writing attributes over the characters that are already
/// there, never by rebuilding the string. Two things have to hold for that to be safe,
/// and neither is visible in a reference image: the pass must leave the text identical — one that
/// did not would run keystroke → reducer → recolour → keystroke without end — and it must survive
/// runs that no longer fit the buffer they were lexed from, because the two are a state apart.
@Suite("Hunk editor colouring")
@MainActor
struct HunkEditorColouringTests {
    @Test("Colouring leaves the characters exactly as they were")
    func colouringIsNotATextChange() {
        let coloured = colouring(
            "let x = 1",
            runs: [TokenRun(kind: .keyword, range: 0..<3), TokenRun(kind: .number, range: 8..<9)]
        )

        #expect(String(coloured.characters) == "let x = 1")
    }

    @Test("The runs land on the buffer, and the text between them keeps the plain code colour")
    func runsReachTheBuffer() {
        let colors = Theme.resolved(for: .light).colors
        let coloured = colouring("let x = 1", runs: [TokenRun(kind: .keyword, range: 0..<3)])

        #expect(colour(of: coloured, at: 0) == colors.token(for: .keyword))
        #expect(colour(of: coloured, at: 5) == colors.codeForeground)
    }

    /// The runs and the buffer are a state apart: a keystroke reaches the editor before the lex
    /// that answers it, so every pass runs at least once over runs that are one edit stale.
    @Test("A run past the end of the buffer costs a colour and never a character")
    func staleRunsAreClamped() {
        let coloured = colouring(
            "let",
            runs: [TokenRun(kind: .keyword, range: 0..<3), TokenRun(kind: .number, range: 40..<48)]
        )

        #expect(String(coloured.characters) == "let")
        #expect(colour(of: coloured, at: 0) == Theme.resolved(for: .light).colors.token(for: .keyword))
    }

    @Test("A buffer with no runs at all is the plain code colour throughout")
    func withoutRunsTheBufferIsPlain() {
        let colors = Theme.resolved(for: .light).colors
        let coloured = colouring("plain text", runs: [])

        #expect(coloured.runs.count == 1)
        #expect(colour(of: coloured, at: 4) == colors.codeForeground)
    }

    // MARK: - Driving the pass

    /// Through the real view, so the test cannot pass over a copy of the mapping that the editor
    /// does not use.
    private func colouring(_ text: String, runs: [TokenRun]) -> AttributedString {
        let editor = HunkEditor(
            source: text,
            caretOffset: 0,
            sourceTokens: runs,
            onBufferChange: { _ in },
            onEscape: {},
            onSave: {}
        )
        return editor.colouredForTesting(AttributedString(text), using: Theme.resolved(for: .light))
    }

    private func colour(of text: AttributedString, at offset: Int) -> Color? {
        let index = text.utf16.index(text.startIndex, offsetBy: offset)
        return text.runs.first { $0.range.contains(index) }?.foregroundColor
    }
}
