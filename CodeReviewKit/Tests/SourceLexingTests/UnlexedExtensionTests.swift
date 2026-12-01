import Testing

@testable import SourceLexing

@Suite("Unlexed extension", .tags(.languageRequest))
struct UnlexedExtensionTests {
    @Test("A file no lexer claims answers with its own extension")
    func namesTheExtension() {
        #expect(SourceLanguage.unlexedExtension(of: "lib/client.rb") == ".rb")
        #expect(SourceLanguage.unlexedExtension(of: "Sources/Main.KT") == ".kt")
        #expect(SourceLanguage.unlexedExtension(of: "docs/notes.txt") == ".txt")
    }

    @Test("A lexed file answers with nothing")
    func lexedFilesAreSilent() {
        #expect(SourceLanguage.unlexedExtension(of: "Package.swift") == nil)
        #expect(SourceLanguage.unlexedExtension(of: "src/types.d.ts") == nil)
        #expect(SourceLanguage.unlexedExtension(of: ".github/workflows/pr.yml") == nil)
        #expect(SourceLanguage.unlexedExtension(of: ".zshrc") == nil)
        #expect(SourceLanguage.unlexedExtension(of: "docs/README.md") == nil)
    }

    @Test("A name that carries no extension answers with nothing")
    func extensionlessNamesAreSilent() {
        #expect(SourceLanguage.unlexedExtension(of: "Makefile") == nil)
        #expect(SourceLanguage.unlexedExtension(of: "LICENSE") == nil)
        #expect(SourceLanguage.unlexedExtension(of: ".gitignore") == nil)
        #expect(SourceLanguage.unlexedExtension(of: "Sources/notes.") == nil)
    }
}
