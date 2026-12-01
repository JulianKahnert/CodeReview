import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// Checks the working-tree implementation against real repositories.
///
/// The demo implementation defines the shape the UI is built on; these tests confirm libgit2
/// produces the same shape for the same repository state, which is the second half of the split
/// described in the architecture decisions. Each case builds the repository with the real `git`
/// binary and reads it back through the seam, so the fixture is git's own idea of the state rather
/// than libgit2's.
@Suite("Working tree repository", .tags(.openRepository))
struct WorkingTreeRepositoryTests {
    @Test("Staged and unstaged changes are reported together, as one working-tree diff")
    func stagedAndUnstagedTogether() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["tracked.txt": "one\ntwo\nthree\n"])
            try repository.write("one\nTWO\nthree\n", to: "tracked.txt")
            try repository.git(["add", "tracked.txt"])
            try repository.write("one\nTWO\nTHREE\n", to: "tracked.txt")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.map(\.path) == ["tracked.txt"])
            let hunk = try #require(files.first?.diff.hunks?.first)
            #expect(hunk.lines.filter { $0.kind == .addition }.map(\.text) == ["TWO", "THREE"])
            #expect(hunk.lines.filter { $0.kind == .removal }.map(\.text) == ["two", "three"])
        }
    }

    @Test("A file with no changes never reaches the review")
    func unchangedFilesAreAbsent() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit([
                "README.md": "# Title\n",
                "LICENSE": "MIT\n"
            ])
            try repository.write("# Title\n\nMore.\n", to: "README.md")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.map(\.path) == ["README.md"])
        }
    }

    @Test("An untracked file is reported as an addition, not skipped")
    func untrackedFile() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["README.md": "# Title\n"])
            try repository.write("print(\"hi\")\n", to: "Sources/new.swift")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.map(\.path) == ["Sources/new.swift"])
            #expect(files.first?.change == .added)
            let hunk = try #require(files.first?.diff.hunks?.first)
            #expect(hunk.lines.map(\.kind) == [.addition])
            #expect(hunk.lines.map(\.text) == ["print(\"hi\")"])
        }
    }

    @Test("An ignored file stays out of the review")
    func ignoredFile() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit([
                "README.md": "# Title\n",
                ".gitignore": "build/\n"
            ])
            try repository.write("noise\n", to: "build/artifact.txt")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.isEmpty)
        }
    }

    @Test("A rename is reported as a rename, with the path it came from")
    func rename() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["notes/client.md": String(repeating: "shared line\n", count: 20)])
            try FileManager.default.createDirectory(
                at: repository.root.appending(path: "docs"),
                withIntermediateDirectories: true
            )
            try repository.git(["mv", "notes/client.md", "docs/client.md"])

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.map(\.path) == ["docs/client.md"])
            #expect(files.first?.change == .renamed(from: "notes/client.md"))
        }
    }

    @Test("A move done with `mv` instead of `git mv` is still reported as a rename")
    func unstagedMove() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["notes/client.md": String(repeating: "shared line\n", count: 20)])
            try FileManager.default.createDirectory(
                at: repository.root.appending(path: "docs"),
                withIntermediateDirectories: true
            )
            try FileManager.default.moveItem(
                at: repository.root.appending(path: "notes/client.md"),
                to: repository.root.appending(path: "docs/client.md")
            )

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let changes = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all)

            #expect(changes.files.map(\.path) == ["docs/client.md"])
            #expect(changes.files.first?.change == .renamed(from: "notes/client.md"))
            #expect(changes.files.first?.diff == .text([]))
            // A working tree is read whole every time, so there is never anything to admit about the
            // answer — the invariant `ChangeSet`'s own documentation states.
            #expect(changes.notice == nil)
        }
    }

    @Test("An unstaged move with a small edit is one rename showing only the changed lines")
    func unstagedMoveWithEdits() async throws {
        try await withTemporaryRepository { repository in
            let lines = (1...20).map { "line \($0)" }
            try repository.commit(["notes/client.md": lines.joined(separator: "\n") + "\n"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "notes/client.md"))
            let edited = lines.dropLast() + ["line twenty CHANGED"]
            try repository.write(edited.joined(separator: "\n") + "\n", to: "docs/client.md")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            // GitHub's rule: similar enough is a rename, and the diff carries only
            // the edit — not the whole file as an addition.
            #expect(files.map(\.path) == ["docs/client.md"])
            #expect(files.first?.change == .renamed(from: "notes/client.md"))
            let hunk = try #require(files.first?.diff.hunks?.first)
            #expect(hunk.lines.filter { $0.kind == .addition }.map(\.text) == ["line twenty CHANGED"])
            #expect(hunk.lines.filter { $0.kind == .removal }.map(\.text) == ["line 20"])
        }
    }

    @Test("A moved file rewritten past git's similarity threshold stays delete + add")
    func unstagedMoveBeyondRecognition() async throws {
        try await withTemporaryRepository { repository in
            let original = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"
            let rewritten = (1...20).map { "completely different content \($0)" }.joined(separator: "\n") + "\n"
            try repository.commit(["notes/client.md": original])
            try FileManager.default.removeItem(at: repository.root.appending(path: "notes/client.md"))
            try repository.write(rewritten, to: "docs/client.md")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.map(\.path) == ["docs/client.md", "notes/client.md"])
            #expect(files.map(\.change) == [.added, .deleted])
        }
    }

    @Test("A deletion keeps the path it had, so the reviewer can still find it")
    func deletion() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["gone.txt": "content\n", "kept.txt": "content\n"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "gone.txt"))

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.map(\.path) == ["gone.txt"])
            #expect(files.first?.change == .deleted)
            #expect(files.first?.diff.hunks?.first?.lines.allSatisfy { $0.kind == .removal } == true)
        }
    }

    @Test("A binary file is listed but not rendered as text")
    func binaryFile() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["README.md": "# Title\n"])
            let bytes = Data([0x00, 0x01, 0x02, 0xFF, 0x00, 0x10])
            try bytes.write(to: repository.root.appending(path: "icon.bin"))

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.map(\.path) == ["icon.bin"])
            #expect(files.first?.diff == .binary)
        }
    }

    @Test("Files come back sorted by path, whatever order git listed them in")
    func deterministicOrder() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["m-tracked.txt": "m\n"])
            try repository.write("m changed\n", to: "m-tracked.txt")
            // Several untracked files, deliberately not in sorted order: they are
            // diffed concurrently and arrive in completion order, so this is the case
            // the sort actually exists for.
            for name in ["z-untracked.txt", "a-untracked.txt", "q-untracked.txt", "b-untracked.txt"] {
                try repository.write("\(name)\n", to: name)
            }

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(
                files.map(\.path) == [
                    "a-untracked.txt", "b-untracked.txt", "m-tracked.txt",
                    "q-untracked.txt", "z-untracked.txt"
                ]
            )
        }
    }

    @Test("A repository with no commits yet lists its files instead of failing")
    func repositoryWithoutCommits() async throws {
        try await withTemporaryRepository { repository in
            try repository.write("# New project\n", to: "README.md")
            try repository.write("print(\"hi\")\n", to: "Sources/main.swift")
            try repository.git(["add", "README.md"])

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            // The staged file comes through the diff against the empty tree, the other
            // through the untracked listing; both are additions.
            #expect(files.map(\.path) == ["README.md", "Sources/main.swift"])
            #expect(files.allSatisfy { $0.change == .added })
        }
    }

    @Test("A file replaced by a symlink is reported without losing the rest of the review")
    func typeChange() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit([
                "config.yml": "port: 8080\n",
                "shared/config.yml": "port: 9090\n",
                "other.txt": "other\n"
            ])
            try repository.write("other changed\n", to: "other.txt")
            try FileManager.default.removeItem(at: repository.root.appending(path: "config.yml"))
            try FileManager.default.createSymbolicLink(
                at: repository.root.appending(path: "config.yml"),
                withDestinationURL: repository.root.appending(path: "shared/config.yml")
            )

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            // git splits a type change into two patch sections for one status record;
            // both files have to survive that.
            #expect(files.map(\.path) == ["config.yml", "other.txt"])
            let hunks = try #require(files.first?.diff.hunks)
            #expect(hunks.isEmpty == false)
            #expect(Set(hunks.map(\.id)).count == hunks.count)
        }
    }

    @Test("A path containing a space does not take the whole review down with it")
    func pathWithSpace() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit([
                "Preview Content/notes.md": "# Notes\n",
                "plain.txt": "plain\n"
            ])
            try repository.write("# Notes\n\nMore.\n", to: "Preview Content/notes.md")
            try repository.write("plain changed\n", to: "plain.txt")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            #expect(files.map(\.path) == ["Preview Content/notes.md", "plain.txt"])
            #expect(files.first?.diff.hunks?.isEmpty == false)
        }
    }

    @Test("Opening a subdirectory reviews the whole repository, with paths from its root")
    func openingASubdirectory() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["root.txt": "root\n", "sub/tracked.txt": "tracked\n"])
            try repository.write("root changed\n", to: "root.txt")
            try repository.write("new\n", to: "sub/untracked.txt")
            try repository.write("also new\n", to: "root-untracked.txt")

            let files = try await ReviewAdapter.libGit2.changedFiles(
                .workingTree(WorkingTreeGrants.grantForTesting(repository.root.appending(path: "sub"))),
                .default,
                .all
            ).files

            // Untracked paths are relative to git's working directory, so without
            // resolving to the top level `sub/untracked.txt` would arrive as bare
            // `untracked.txt` and `root-untracked.txt` would vanish entirely.
            #expect(files.map(\.path) == ["root-untracked.txt", "root.txt", "sub/untracked.txt"])
        }
    }

    @Test("A file untracked with `git rm --cached` appears once, not twice")
    func fileRemovedFromTheIndexButStillOnDisk() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["secrets.env": "TOKEN=1\n"])
            try repository.git(["rm", "--cached", "secrets.env"])

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            // git reports it as both deleted and untracked; the path is the identity
            // the tree and both ForEach loops key on, so it must appear once.
            #expect(files.map(\.path) == ["secrets.env"])
        }
    }

    @Test("A comment added by the reviewer shows up as an ordinary added line")
    func locallyAddedCommentIsAnOrdinaryAddition() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["Sources/App.swift": "struct App {\n    let value = 1\n}\n"])
            try repository.write(
                "struct App {\n    // TODO(review): name this\n    let value = 1\n}\n",
                to: "Sources/App.swift"
            )

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            let additions = try #require(files.first?.diff.hunks?.first?.lines.filter { $0.kind == .addition })
            #expect(additions.map(\.text) == ["    // TODO(review): name this"])
        }
    }

    // MARK: - Context size

    @Test("A wider context brings more unchanged lines, and merges hunks that meet")
    func widerContext() async throws {
        try await withTemporaryRepository { repository in
            let original = (1...40).map { "line \($0)" }
            try repository.commit(["Sources/App.swift": original.joined(separator: "\n") + "\n"])
            var edited = original
            edited[9] = "line 10 changed"
            edited[19] = "line 20 changed"
            try repository.write(edited.joined(separator: "\n") + "\n", to: "Sources/App.swift")

            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let standard = try await ReviewAdapter.libGit2
                .changedFiles(review, .default, .all).files
            let wide = try await ReviewAdapter.libGit2
                .changedFiles(review, .lines(10), .all).files

            // Nine unchanged lines between the two changes: three of context leaves a gap
            // and so two hunks, ten closes it into one.
            #expect(standard.first?.diff.hunks?.count == 2)
            let merged = try #require(wide.first?.diff.hunks)
            #expect(merged.count == 1)
            #expect(merged[0].lines.filter { $0.kind == .addition }.map(\.text)
                == ["line 10 changed", "line 20 changed"])
            #expect(merged[0].lines.count > standard.first?.diff.hunks?.flatMap(\.lines).count ?? 0)
        }
    }

    @Test("A folder that is not a repository is reported as such")
    func notARepository() async throws {
        let folder = URL.temporaryDirectory.appending(path: "CodeReviewTests-plain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        await #expect(throws: ReviewError.notARepository(path: folder.path(percentEncoded: false))) {
            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(folder))
            try await ReviewAdapter.libGit2.changedFiles(review, .default, .all)
        }
    }
}
