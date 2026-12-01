import SourceLexing
import Testing

@testable import ReviewUI

@Suite("Comment syntax", .tags(.reviewTodo))
struct CommentSyntaxTests {
    @Test("Swift comments with //")
    func swift() {
        #expect(CommentSyntax.lineToken(for: .swift) == "//")
    }

    @Test("YAML and shell comment with #")
    func hashLanguages() {
        #expect(CommentSyntax.lineToken(for: .yaml) == "#")
        #expect(CommentSyntax.lineToken(for: .shell) == "#")
    }

    @Test("A language with no line comment falls back to //, never to a refusal")
    func languagesWithoutOneFallBack() {
        // JSON has no line comment at all, and a plain file is one nothing is known about: the
        // reviewer sees the line in the diff at once and ⌘Z takes it back.
        #expect(CommentSyntax.lineToken(for: .json) == "//")
        #expect(CommentSyntax.lineToken(for: .plain) == "//")
    }

    @Test("The token follows the path's language, dotfiles included")
    func theTokenComesFromThePath() {
        #expect(CommentSyntax.lineToken(for: SourceLanguage(path: ".github/workflows/pr.yml")) == "#")
        #expect(CommentSyntax.lineToken(for: SourceLanguage(path: ".zshrc")) == "#")
        #expect(CommentSyntax.lineToken(for: SourceLanguage(path: "Makefile")) == "//")
    }
}
