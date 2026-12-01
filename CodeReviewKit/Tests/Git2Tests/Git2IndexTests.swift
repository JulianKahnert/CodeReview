import Foundation
import Testing

@testable import Git2

/// The index half of the wrapper — the only half that writes.
///
/// Everything here is checked against the `git` binary rather than against libgit2, because
/// agreeing with itself is exactly what a ported index write must not be allowed to do: what
/// matters is that `git` sees the entry the mark meant to record, and that libgit2 sees the
/// attribute `git check-attr` reports (issue #48).
@Suite("Git2 index")
struct Git2IndexTests {
    @Test("A blob written and pointed at is what git reads back out of the index")
    func addRecordsTheEntry() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")

        let index = try repository.opened.index()
        let id = try repository.opened.writeBlob(Data("two\n".utf8))
        try index.add(Git2Entry(path: "a.txt", mode: 0o100644, id: id))
        try index.write()

        #expect(try TemporaryRepository.git(["cat-file", "blob", ":0:a.txt"], in: repository.url) == "two\n")
        #expect(
            try TemporaryRepository.git(["ls-files", "--stage", "--", "a.txt"], in: repository.url)
                .hasPrefix("100644")
        )
    }

    @Test("Nothing reaches the index file until it is written")
    func writingIsTheOnlyWrite() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")
        let before = try Data(contentsOf: repository.url.appending(path: ".git/index"))

        let index = try repository.opened.index()
        let id = try repository.opened.writeBlob(Data("two\n".utf8))
        try index.add(Git2Entry(path: "a.txt", mode: 0o100644, id: id))

        // A mark that refuses part way through must leave the index exactly as it was, which is
        // what lets a checkbox never claim what the index does not hold (ADR-009).
        #expect(try Data(contentsOf: repository.url.appending(path: ".git/index")) == before)
    }

    @Test("The stage-0 entry reports the mode and the blob git recorded")
    func entryReportsWhatGitRecorded() throws {
        let repository = try TemporaryRepository()
        try repository.write("script.sh", "#!/bin/sh\n")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: repository.url.appending(path: "script.sh").path(percentEncoded: false)
        )
        try repository.commitAll("first")

        let entry = try #require(try repository.opened.index().entry(at: "script.sh"))
        #expect(entry.mode == 0o100755)
        let listed = try TemporaryRepository.git(["ls-files", "--stage", "--", "script.sh"], in: repository.url)
        #expect(listed.contains(entry.id))
        #expect(try repository.opened.blob(withID: entry.id) == Data("#!/bin/sh\n".utf8))
    }

    @Test("A path with no entry answers nil rather than failing")
    func absentEntryIsNil() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")

        #expect(try TemporaryRepository.git(["ls-files", "--", "gone.txt"], in: repository.url).isEmpty)
        #expect(try repository.opened.index().entry(at: "gone.txt") == nil)
    }

    @Test("An index another process wrote refuses the write rather than clobbering it")
    func aStaleIndexRefusesToBeWritten() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.write("b.txt", "one\n")
        try repository.commitAll("first")

        let index = try repository.opened.index()
        // What a mark computes between reading the index and writing it — the head tree, the
        // attributes, the working tree, a full index-to-workdir diff, the splice — takes long
        // enough for a `git add` in a terminal to land in between, and interoperating with one
        // is a promise the review makes (ADR-009).
        try repository.write("b.txt", "staged elsewhere\n")
        try TemporaryRepository.git(["add", "b.txt"], in: repository.url)

        let id = try repository.opened.writeBlob(Data("two\n".utf8))
        try index.add(Git2Entry(path: "a.txt", mode: 0o100644, id: id))
        #expect(throws: Git2StaleIndexError.self) { try index.write() }

        // Refusing is the safe direction: the other process's work is intact and the mark's is
        // nowhere, which is what leaves the checkbox where it was (ADR-009).
        #expect(
            try TemporaryRepository.git(["cat-file", "blob", ":0:b.txt"], in: repository.url)
                == "staged elsewhere\n"
        )
        #expect(try TemporaryRepository.git(["cat-file", "blob", ":0:a.txt"], in: repository.url) == "one\n")
    }

    @Test("Adding from the working tree records a symlink as the path it names")
    func addFromWorkingTreeKeepsTheLink() throws {
        let repository = try TemporaryRepository()
        try repository.write("target.txt", "content\n")
        try repository.commitAll("first")
        try FileManager.default.createSymbolicLink(
            atPath: repository.url.appending(path: "link.txt").path(percentEncoded: false),
            withDestinationPath: "target.txt"
        )

        let index = try repository.opened.index()
        try index.addFromWorkingTree("link.txt")
        try index.write()

        // A symlink's blob is the path it names, unterminated — never the destination's bytes.
        #expect(
            try TemporaryRepository.git(["ls-files", "--stage", "--", "link.txt"], in: repository.url)
                .hasPrefix("120000")
        )
        #expect(try TemporaryRepository.git(["cat-file", "blob", ":0:link.txt"], in: repository.url) == "target.txt")
    }

    @Test("Removing an entry leaves the file on disk and takes the entry out")
    func removeIsForceRemove() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")

        let index = try repository.opened.index()
        try index.remove("a.txt")
        try index.write()

        #expect(try repository.opened.index().entry(at: "a.txt") == nil)
        #expect(FileManager.default.fileExists(atPath: repository.url.appending(path: "a.txt").path()))
        // Removing a path that has no entry is what the old half of a move needs, so it is a
        // no-op rather than a failure.
        try index.remove("never-there.txt")
    }

    @Test("An unmerged path is reported as conflicted, an ordinary one is not")
    func conflictsAreVisible() throws {
        let repository = try TemporaryRepository()
        try repository.write("shared.txt", "base\n")
        try repository.write("other.txt", "other\n")
        try repository.commitAll("base")
        try TemporaryRepository.git(["checkout", "-b", "side"], in: repository.url)
        try repository.write("shared.txt", "side\n")
        try repository.commitAll("side")
        try TemporaryRepository.git(["checkout", "main"], in: repository.url)
        try repository.write("shared.txt", "main\n")
        try repository.commitAll("main")
        // Exits non-zero by design: the conflict *is* the fixture.
        _ = try? TemporaryRepository.git(["merge", "side"], in: repository.url)

        let index = try repository.opened.index()
        #expect(index.hasConflict(at: "shared.txt"))
        #expect(index.hasConflict(at: "other.txt") == false)
    }

    // MARK: - Filters

    @Test("A path handed to a filter driver names it, and an ordinary path names none")
    func filterAttributeIsVisible() throws {
        let repository = try TemporaryRepository()
        // Exactly what `git lfs track "*.bin"` writes into `.gitattributes`.
        try repository.write(".gitattributes", "*.bin filter=lfs -text\n")
        try repository.write("asset.bin", "payload\n")
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")

        // libgit2 has a driver for `crlf` and `ident` and for nothing else, so a path naming any
        // other filter would be staged unfiltered — which is why the name has to be visible at all
        // (issue #48). Held against `git check-attr`, so the refusal gate answers what git does.
        #expect(
            try TemporaryRepository.git(["check-attr", "filter", "--", "asset.bin"], in: repository.url)
                == "asset.bin: filter: lfs\n"
        )
        #expect(try repository.opened.filterName(for: "asset.bin") == "lfs")
        #expect(
            try TemporaryRepository.git(["check-attr", "filter", "--", "a.txt"], in: repository.url)
                == "a.txt: filter: unspecified\n"
        )
        #expect(try repository.opened.filterName(for: "a.txt") == nil)
    }

    @Test("Cleaning is the identity where no filter applies, and normalises line endings where one does")
    func cleaningMatchesGit() throws {
        let repository = try TemporaryRepository()
        try repository.write(".gitattributes", "*.txt text eol=lf\n")
        try repository.write("a.txt", "one\n")
        try repository.write("raw.bin", "one\n")
        try repository.commitAll("first")

        let crlf = Data("one\r\ntwo\r\n".utf8)
        // `text` is the built-in crlf filter, which libgit2 does have a driver for — so the mark's
        // spliced bytes go into the object database the same way `git hash-object --path` puts
        // them there, which is what the ids are held against rather than the bytes alone.
        #expect(try repository.opened.cleaned(crlf, at: "a.txt") == Data("one\ntwo\n".utf8))
        #expect(try repository.opened.cleaned(crlf, at: "raw.bin") == crlf)
        #expect(try repository.opened.cleaned(Data(), at: "a.txt").isEmpty)

        try repository.write("crlf.txt", "one\r\ntwo\r\n")
        for path in ["a.txt", "raw.bin"] {
            let hashed = try TemporaryRepository.git(
                ["hash-object", "--path", path, "--", "crlf.txt"],
                in: repository.url
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(try repository.opened.writeBlob(repository.opened.cleaned(crlf, at: path)) == hashed)
        }
    }

    // MARK: - Writing a tree from the index

    @Test("The index writes as a tree object, matching git's own answer")
    func writesTreeMatchingGit() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")
        try repository.write("b.txt", "two\n")
        try TemporaryRepository.git(["add", "-A"], in: repository.url)

        let written = try repository.opened.index().writeTree()

        let expected = try TemporaryRepository.git(["write-tree"], in: repository.url)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(written == expected)
        #expect(try TemporaryRepository.git(["cat-file", "-t", written], in: repository.url).contains("tree"))
    }

    /// A fresh repository handle for the staged half: `git_repository_index` caches the index
    /// object its first call loads, so reading it again through the same handle after an external
    /// `git add` — as every other case in this file already avoids by calling `.index()` only once
    /// — would see the count it started with rather than what changed underneath it on disk.
    @Test("An index is empty exactly when nothing is staged, matching git's own read")
    func indexIsEmptyMatchesGit() throws {
        let clean = try TemporaryRepository()
        #expect(try clean.opened.index().isEmpty)
        #expect(try TemporaryRepository.git(["ls-files", "--stage"], in: clean.url).isEmpty)

        let staged = try TemporaryRepository()
        try staged.write("a.txt", "one\n")
        try TemporaryRepository.git(["add", "-A"], in: staged.url)
        let reopened = try Git2Repository.open(at: staged.url)

        #expect(try !reopened.index().isEmpty)
        #expect(try !TemporaryRepository.git(["ls-files", "--stage"], in: staged.url).isEmpty)
    }

    // MARK: - A tree's own entries

    @Test("A tree entry reports the id and mode git recorded, and absence answers nil")
    func treeEntries() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")

        let tree = try #require(try repository.opened.headTree())
        let entry = try #require(try tree.entry(at: "a.txt"))
        #expect(entry.mode == 0o100644)
        #expect(try repository.opened.blob(withID: entry.id) == Data("one\n".utf8))
        #expect(try tree.entry(at: "gone.txt") == nil)

        let listed = try TemporaryRepository.git(["ls-tree", "HEAD", "--", "a.txt"], in: repository.url)
        #expect(listed.hasPrefix("100644 blob \(entry.id)"))
        #expect(try TemporaryRepository.git(["ls-tree", "HEAD", "--", "gone.txt"], in: repository.url).isEmpty)
    }

    @Test("A tree's own id is the object id git wrote it under")
    func treeIDMatchesGit() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")

        let tree = try #require(try repository.opened.headTree())

        let expected = try TemporaryRepository.git(["rev-parse", "HEAD^{tree}"], in: repository.url)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(tree.id == expected)
    }
}
