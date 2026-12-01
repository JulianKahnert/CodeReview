import Foundation
import Testing

@testable import Git2

/// Ignore rules handed to one open repository — how a granted global ignore file reaches the
/// review without unpinning the search paths (ADR-007).
@Suite("Git2 ignore rules")
struct Git2IgnoreTests {
    @Test("Added rules keep an untracked file out of the status")
    func addedRulesHideFromStatus() throws {
        let repository = try TemporaryRepository()
        try repository.write("README.md", "# Title\n")
        try repository.commitAll("first")
        try repository.write(".DS_Store", "noise\n")
        try repository.write("fresh.txt", "new\n")

        try repository.opened.addIgnoreRules(".DS_Store\n")

        #expect(try repository.opened.status().map(\.path) == ["fresh.txt"])
    }

    @Test("Added rules keep an untracked file out of the untracked diff")
    func addedRulesHideFromDiff() throws {
        let repository = try TemporaryRepository()
        try repository.write("README.md", "# Title\n")
        try repository.commitAll("first")
        try repository.write(".claude/settings.local.json", "{}\n")
        try repository.write("fresh.txt", "new\n")

        try repository.opened.addIgnoreRules("**/.claude/settings.local.json\n")

        let diff = try repository.opened.diffIndexToWorkingTree(Git2DiffOptions(includesUntracked: true))
        #expect(diff.deltas.map(\.newPath) == ["fresh.txt"])
    }

    @Test("Added rules never hide a tracked file's changes")
    func trackedFilesStayVisible() throws {
        let repository = try TemporaryRepository()
        try repository.write("debug.log", "one\n")
        try repository.commitAll("first")
        try repository.write("debug.log", "two\n")

        try repository.opened.addIgnoreRules("*.log\n")

        #expect(try repository.opened.status().map(\.path) == ["debug.log"])
    }

    @Test("Added rules outrank a negation in the repository's own .gitignore, unlike git's global file")
    func addedRulesOutrankRepositoryNegation() throws {
        let repository = try TemporaryRepository()
        try repository.write(".gitignore", "!keep.log\n")
        try repository.commitAll("first")
        try repository.write("keep.log", "kept\n")

        try repository.opened.addIgnoreRules("*.log\n")

        // libgit2 consults its in-memory rules before any `.gitignore` (`ignore.c`), where git
        // would let the repository's `!keep.log` win over `core.excludesFile`.
        #expect(try repository.opened.status().isEmpty)
    }

    @Test("Rules live only as long as the open repository")
    func rulesAreNotPersisted() throws {
        let repository = try TemporaryRepository()
        try repository.write("README.md", "# Title\n")
        try repository.commitAll("first")
        try repository.write(".DS_Store", "noise\n")

        try repository.opened.addIgnoreRules(".DS_Store\n")

        let reopened = try Git2Repository.open(at: repository.url)
        #expect(try reopened.status().map(\.path) == [".DS_Store"])
    }
}
