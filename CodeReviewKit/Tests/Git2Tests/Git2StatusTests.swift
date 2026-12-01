import Foundation
import Testing

@testable import Git2

/// The status half of the wrapper. What matters here is the *pair* — `HEAD` against the index and
/// the index against the worktree — because a mark is derived from the two together, and a status
/// that collapsed them into one answer could not say whether a file is half staged.
@Suite("Git2 status")
struct Git2StatusTests {
    @Test("A file staged and then edited again reports both halves")
    func partlyStaged() throws {
        let repository = try TemporaryRepository()
        try repository.write("tracked.txt", "one\n")
        try repository.commitAll("first")
        try repository.write("tracked.txt", "two\n")
        try TemporaryRepository.git(["add", "tracked.txt"], in: repository.url)
        try repository.write("tracked.txt", "three\n")

        let entry = try #require(try repository.opened.status().first)
        #expect(entry.path == "tracked.txt")
        #expect(entry.headToIndex == .modified)
        #expect(entry.indexToWorkingTree == .modified)
        #expect(entry.isConflicted == false)
    }

    @Test("A fully staged file reports nothing on the worktree side")
    func fullyStaged() throws {
        let repository = try TemporaryRepository()
        try repository.write("tracked.txt", "one\n")
        try repository.commitAll("first")
        try repository.write("tracked.txt", "two\n")
        try TemporaryRepository.git(["add", "tracked.txt"], in: repository.url)

        let entry = try #require(try repository.opened.status().first)
        #expect(entry.headToIndex == .modified)
        #expect(entry.indexToWorkingTree == nil)
    }

    @Test("An untracked file reports only a worktree side, and an ignored one stays out")
    func untrackedAndIgnored() throws {
        let repository = try TemporaryRepository()
        try repository.write(".gitignore", "build/\n")
        try repository.commitAll("first")
        try repository.write("fresh.txt", "new\n")
        try repository.write("build/artifact.txt", "noise\n")

        let entries = try repository.opened.status()
        #expect(entries.map(\.path) == ["fresh.txt"])
        #expect(entries.first?.headToIndex == nil)
        #expect(entries.first?.indexToWorkingTree == .untracked)
    }

    @Test("A staged rename says where it came from")
    func stagedRename() throws {
        let repository = try TemporaryRepository()
        try repository.write("notes/client.md", String(repeating: "shared line\n", count: 20))
        try repository.commitAll("first")
        try TemporaryRepository.git(["mv", "notes/client.md", "docs.md"], in: repository.url)

        let entry = try #require(try repository.opened.status().first)
        #expect(entry.path == "docs.md")
        #expect(entry.originalPath == "notes/client.md")
        #expect(entry.headToIndex == .renamed)
    }

    @Test("A rename is found whatever the repository's configuration says about renames")
    func renameDetectionIsNotConfigurable() throws {
        let repository = try TemporaryRepository()
        try repository.write("notes/client.md", String(repeating: "shared line\n", count: 20))
        try repository.commitAll("first")
        // git's own switches for this, at the one level the pinned search paths still read
        // (ADR-007). The review's answer must not move with them, and it cannot: libgit2 reads
        // `status.renames` nowhere, and `diff.renames` only when the find options carry no flag —
        // where status always passes `GIT_DIFF_FIND_FOR_UNTRACKED`.
        try TemporaryRepository.git(["config", "diff.renames", "false"], in: repository.url)
        try TemporaryRepository.git(["config", "status.renames", "false"], in: repository.url)
        try TemporaryRepository.git(["mv", "notes/client.md", "docs.md"], in: repository.url)

        let entry = try #require(try repository.opened.status().first)
        #expect(entry.headToIndex == .renamed)
        #expect(entry.originalPath == "notes/client.md")
    }

    @Test("An unmerged path is reported as conflicted rather than as a modification")
    func conflict() throws {
        let repository = try TemporaryRepository()
        try repository.write("shared.txt", "base\n")
        try repository.commitAll("first")
        try TemporaryRepository.git(["checkout", "-b", "side"], in: repository.url)
        try repository.write("shared.txt", "side\n")
        try repository.commitAll("side")
        try TemporaryRepository.git(["checkout", "main"], in: repository.url)
        try repository.write("shared.txt", "main\n")
        try repository.commitAll("main")
        // Expected to fail — that is what a conflict is.
        _ = try? TemporaryRepository.git(["merge", "side"], in: repository.url)

        let entry = try #require(try repository.opened.status().first)
        #expect(entry.path == "shared.txt")
        // A conflict has no single base, which is why a mark on one is refused rather than
        // guessed at (ADR-007).
        #expect(entry.isConflicted)
    }

    @Test("A clean working tree has nothing to report")
    func clean() throws {
        let repository = try TemporaryRepository()
        try repository.write("tracked.txt", "one\n")
        try repository.commitAll("first")

        #expect(try repository.opened.status().isEmpty)
    }
}
