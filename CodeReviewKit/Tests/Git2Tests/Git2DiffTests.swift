import Foundation
import Testing

@testable import Git2

/// The diff half of the wrapper, against repositories built by `git` itself — so a test cannot pass
/// by agreeing with the code under test about what git would have said.
@Suite("Git2 diff")
struct Git2DiffTests {
    @Test("A staged change and an unstaged one arrive in one diff against HEAD")
    func stagedAndUnstagedTogether() throws {
        let repository = try TemporaryRepository()
        try repository.write("tracked.txt", "one\ntwo\nthree\n")
        try repository.commitAll("first")
        try repository.write("tracked.txt", "one\nTWO\nthree\n")
        try TemporaryRepository.git(["add", "tracked.txt"], in: repository.url)
        try repository.write("tracked.txt", "one\nTWO\nTHREE\n")

        let diff = try repository.opened.diff(
            from: repository.opened.headTree(),
            toWorkingTree: Git2DiffOptions()
        )

        #expect(diff.deltas.map(\.newPath) == ["tracked.txt"])
        #expect(diff.deltas.map(\.change) == [.modified])
        let patch = try diff.patch(at: 0)
        #expect(patch.contains("-two\n-three\n+TWO\n+THREE\n"))
    }

    @Test("The patch is git's own unified format, headers and all")
    func patchIsUnifiedFormat() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        try repository.commitAll("first")
        try repository.write("a.txt", "two\n")

        let patch = try repository.opened
            .diff(from: repository.opened.headTree(), toWorkingTree: Git2DiffOptions())
            .patch(at: 0)

        // The parser splits sections on `diff --git ` and reads `@@` banners; anything else about
        // the text is git's business, which is the point of not writing a second parser.
        #expect(patch.hasPrefix("diff --git a/a.txt b/a.txt\n"))
        #expect(patch.contains("@@ -1 +1 @@"))
    }

    @Test("The context size the review asks for is the context the patch carries")
    func contextLinesAreHonoured() throws {
        let repository = try TemporaryRepository()
        let lines = (1...40).map { "line \($0)" }
        try repository.write("a.txt", lines.joined(separator: "\n") + "\n")
        try repository.commitAll("first")
        var edited = lines
        edited[9] = "line 10 changed"
        edited[19] = "line 20 changed"
        try repository.write("a.txt", edited.joined(separator: "\n") + "\n")

        let base = try repository.opened.headTree()
        let narrow = try repository.opened
            .diff(from: base, toWorkingTree: Git2DiffOptions(contextLines: 3))
            .patch(at: 0)
        let wide = try repository.opened
            .diff(from: base, toWorkingTree: Git2DiffOptions(contextLines: 10))
            .patch(at: 0)

        // Nine unchanged lines between the two changes: three of context leaves a gap and so two
        // hunks, ten closes it into one.
        #expect(narrow.components(separatedBy: "@@ -").count - 1 == 2)
        #expect(wide.components(separatedBy: "@@ -").count - 1 == 1)
    }

    @Test("A rename is paired only once rename detection is asked for")
    func renamesNeedDetection() throws {
        let repository = try TemporaryRepository()
        try repository.write("notes/client.md", String(repeating: "shared line\n", count: 20))
        try repository.commitAll("first")
        try TemporaryRepository.git(["mv", "notes/client.md", "docs.md"], in: repository.url)

        let diff = try repository.opened.diff(
            from: repository.opened.headTree(),
            toWorkingTree: Git2DiffOptions()
        )
        #expect(diff.deltas.map(\.change).sorted { "\($0)" < "\($1)" } == [.added, .deleted])

        try diff.detectRenames()
        #expect(diff.deltas.map(\.change) == [.renamed])
        #expect(diff.deltas.first?.oldPath == "notes/client.md")
        #expect(diff.deltas.first?.newPath == "docs.md")
    }

    @Test("A file replaced by a symlink arrives as a deletion and an addition of the same path")
    func typeChangeSplitsInTwo() throws {
        let repository = try TemporaryRepository()
        try repository.write("config.yml", "port: 8080\n")
        try repository.write("target.yml", "port: 9090\n")
        try repository.commitAll("first")
        try FileManager.default.removeItem(at: repository.url.appending(path: "config.yml"))
        try FileManager.default.createSymbolicLink(
            at: repository.url.appending(path: "config.yml"),
            withDestinationURL: URL(filePath: "target.yml")
        )

        let diff = try repository.opened.diff(
            from: repository.opened.headTree(),
            toWorkingTree: Git2DiffOptions()
        )

        // Two deltas for one path, which is exactly the two patch sections `git diff` prints. The
        // client combines them back into the one file they describe.
        #expect(diff.deltas.map(\.newPath) == ["config.yml", "config.yml"])
        #expect(diff.deltas.map(\.change) == [.deleted, .added])
    }

    @Test("Untracked files take part only when asked for, and then with their content")
    func untrackedContent() throws {
        let repository = try TemporaryRepository()
        try repository.write("kept.txt", "kept\n")
        try repository.commitAll("first")
        try repository.write("fresh/deeper/new.txt", "hello\n")

        #expect(try repository.opened.diffIndexToWorkingTree(Git2DiffOptions()).deltas.isEmpty)

        let diff = try repository.opened.diffIndexToWorkingTree(Git2DiffOptions(includesUntracked: true))
        // Recursed into: a wholly new directory has to arrive as its files, the way
        // `ls-files --others` listed them, not as one entry for the folder.
        #expect(diff.deltas.map(\.newPath) == ["fresh/deeper/new.txt"])
        #expect(diff.deltas.map(\.change) == [.untracked])
        #expect(try diff.patch(at: 0).contains("+hello"))
    }

    @Test("A pathspec is matched literally, so a bracket in a name is not a character class")
    func pathspecIsLiteral() throws {
        let repository = try TemporaryRepository()
        try repository.write("pages/[id].tsx", "one\n")
        try repository.write("pages/i.tsx", "two\n")
        try repository.commitAll("first")
        try repository.write("pages/[id].tsx", "one changed\n")
        try repository.write("pages/i.tsx", "two changed\n")

        let diff = try repository.opened.diffIndexToWorkingTree(
            Git2DiffOptions(paths: ["pages/[id].tsx"])
        )

        #expect(diff.deltas.map(\.newPath) == ["pages/[id].tsx"])
    }

    @Test("Diffing from no tree reads the empty tree, so a first commit's files are additions")
    func emptyTreeBase() throws {
        let repository = try TemporaryRepository()
        try repository.write("README.md", "# New\n")
        try TemporaryRepository.git(["add", "README.md"], in: repository.url)

        #expect(try repository.opened.headTree() == nil)
        let diff = try repository.opened.diff(from: nil, toWorkingTree: Git2DiffOptions())

        #expect(diff.deltas.map(\.newPath) == ["README.md"])
        #expect(diff.deltas.map(\.change) == [.added])
    }

    @Test("A blob is read back byte for byte, binary included")
    func blobRoundTrip() throws {
        let repository = try TemporaryRepository()
        let bytes = Data((0...255).map { UInt8($0) })
        try FileManager.default.createDirectory(
            at: repository.url.appending(path: "assets"),
            withIntermediateDirectories: true
        )
        try bytes.write(to: repository.url.appending(path: "assets/icon.bin"))
        try repository.commitAll("first")

        let tree = try #require(try repository.opened.headTree())
        #expect(try tree.blob(at: "assets/icon.bin") == bytes)
        // Absent rather than an error: a path the tree does not hold is an ordinary answer.
        #expect(try tree.blob(at: "assets/missing.bin") == nil)
    }
}
