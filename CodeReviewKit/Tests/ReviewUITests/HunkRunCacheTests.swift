import Models
import Testing

@testable import ReviewUI

/// The memo that makes the colouring and the intra-line comparison affordable: `hunkContents`
/// re-shapes on every keystroke, scroll tick and divider drag, so a miss here is an
/// O(file) walk on the main actor. A bug in it would miscolour the review quietly rather than fail,
/// which is why it is pinned directly rather than only through the pane.
@Suite("Hunk run cache")
struct HunkRunCacheTests {
    @Test("The same hunk is resolved once and answered from the memo after that")
    func aRepeatedHunkIsACacheHit() {
        let cache = HunkRunCache()
        let hunk = hunk(0, "let x = 1")

        let first = cache.runs(of: hunk, in: "A.swift", language: .swift)
        let second = cache.runs(of: hunk, in: "A.swift", language: .swift)

        #expect(first == second)
        #expect(first.tokens.isEmpty == false)
    }

    /// Two files routinely carry a hunk `id: 0` — the demo fixture's own `Greeting.swift` and
    /// `README.md` do — so the path has to be part of the key or one would answer for the other.
    @Test("Two files with the same hunk id do not answer for each other")
    func thePathIsPartOfTheKey() {
        let cache = HunkRunCache()

        let first = cache.runs(of: hunk(0, "let x = 1"), in: "A.swift", language: .swift)
        let second = cache.runs(of: hunk(0, "struct S {}"), in: "B.swift", language: .swift)

        #expect(first != second)
        #expect(second.tokens[0]?.map(\.kind) == [.keyword, .type])
    }

    @Test("Edited content at the same path and id is resolved again rather than answered stale")
    func changedContentMisses() {
        let cache = HunkRunCache()

        let before = cache.runs(of: hunk(0, "let x = 1"), in: "A.swift", language: .swift)
        let after = cache.runs(of: hunk(0, "let x = \"1\""), in: "A.swift", language: .swift)

        #expect(before.tokens[0]?.map(\.kind) == [.keyword, .number])
        #expect(after.tokens[0]?.map(\.kind) == [.keyword, .string])
    }

    /// The lex has a language and the comparison does not, which is the whole reason the two share
    /// an entry rather than a guard: a moved space in Markdown is still a moved space.
    @Test("A language with no lexer keeps its emphasis and is stored for it", .tags(.intralineDiff))
    func plainTextIsComparedButNotLexed() {
        let cache = HunkRunCache()
        let changed = DiffHunk(
            id: 0,
            oldStart: 1,
            oldCount: 1,
            newStart: 1,
            newCount: 1,
            heading: "",
            lines: [.removal(0, old: 1, "a note"), .addition(1, new: 1, "a  note")]
        )

        let runs = cache.runs(of: changed, in: "A.md", language: .plain)

        #expect(runs.tokens.isEmpty)
        #expect(runs.emphasis[0] == [1..<2])
        #expect(runs.emphasis[1] == [1..<3])
        // The buffer memo is the editor's, and the editor has no counterpart to compare against.
        #expect(cache.runs(inBuffer: "let x = 1", language: .plain).isEmpty)
    }

    /// The editor gate widened from "Swift only" to "anything but plain"; this pins
    /// TypeScript as the new language and YAML as the regression, since it already coloured the
    /// diff pane but not the editor before this change.
    @Test("The insert buffer colours TypeScript and YAML too, not only Swift", .tags(.typeScriptSyntax))
    func insertBufferColoursEveryLanguageButPlain() {
        let cache = HunkRunCache()

        #expect(cache.runs(inBuffer: "const x: number = 1", language: .typescript).isEmpty == false)
        #expect(cache.runs(inBuffer: "name: pr\n", language: .yaml).isEmpty == false)
        #expect(cache.runs(inBuffer: "# a note", language: .plain).isEmpty)
    }

    /// The buffer changes on every keystroke, so this memo is not for the keystrokes — it is for
    /// the scroll ticks and divider drags that re-read `hunkContents` between them.
    @Test("The insert buffer is re-lexed only when it actually differs")
    func theBufferMemoHoldsBetweenKeystrokes() {
        let cache = HunkRunCache()

        let first = cache.runs(inBuffer: "let x = 1", language: .swift)
        let repeated = cache.runs(inBuffer: "let x = 1", language: .swift)
        let typed = cache.runs(inBuffer: "let x = 12", language: .swift)

        #expect(first == repeated)
        #expect(typed != first)
    }

    private func hunk(_ id: Int, _ text: String) -> DiffHunk {
        DiffHunk(
            id: id,
            oldStart: 1,
            oldCount: 0,
            newStart: 1,
            newCount: 1,
            heading: "",
            lines: [.addition(0, new: 1, text)]
        )
    }
}
