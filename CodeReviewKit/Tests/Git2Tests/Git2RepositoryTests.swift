import Foundation
import Testing

@testable import Git2

/// The wrapper against real repositories on disk. `.demo` cannot serve these: what is under test is
/// precisely whether libgit2 answers what `git` did, so there has to be a repository for it to read.
@Suite("Git2 repository")
struct Git2RepositoryTests {
    @Test("A repository opens at its root")
    func opensAtRoot() throws {
        let repository = try TemporaryRepository()
        let opened = try Git2Repository.open(at: repository.url)
        #expect(opened.workdir == repository.url.standardizedFileURL)
        #expect(opened.isBare == false)
    }

    @Test("A subdirectory discovers the root above it")
    func discoversRootFromSubdirectory() throws {
        let repository = try TemporaryRepository()
        let nested = repository.url.appending(path: "deep/nested", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        let opened = try Git2Repository.discover(from: nested)
        // The panel's grant covers the chosen folder; this is the call that finds what lies above
        // it, which is why the sandbox has to ask about it separately (issue #48 §4).
        #expect(opened.workdir == repository.url.standardizedFileURL)
    }

    @Test("A folder that is not a repository fails with libgit2's own message")
    func refusesAFolderThatIsNotARepository() throws {
        let folder = try TemporaryRepository.makeEmptyFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(throws: Git2Error.self) {
            try Git2Repository.open(at: folder)
        }
    }

    @Test("A repository with no commits yet reports an unborn HEAD rather than failing")
    func reportsUnbornHead() throws {
        let repository = try TemporaryRepository()
        #expect(repository.opened.isHeadUnborn)
        // Not an error: the no-commits-yet case is a state the review has to render, and a
        // wrapper that threw here would push that decision up into the client.
        #expect(try repository.opened.headCommitID() == nil)
    }

    @Test("After a commit, HEAD resolves to its full object id")
    func resolvesHeadAfterACommit() throws {
        let repository = try TemporaryRepository()
        try repository.write("README.md", "hello\n")
        let committed = try repository.commitAll("first")

        let head = try #require(try repository.opened.headCommitID())
        #expect(head == committed)
        #expect(head.count == 40)
    }

    // MARK: - Committing a written tree

    @Test("A commit onto an unborn branch has no parent, and git reads it back the same way")
    func commitsOntoAnUnbornBranch() throws {
        let repository = try TemporaryRepository()
        try repository.write("README.md", "hello\n")
        try TemporaryRepository.git(["add", "-A"], in: repository.url)
        let tree = try repository.opened.index().writeTree()

        let committed = try repository.opened.commit(
            tree: tree,
            message: "first",
            author: Git2Signature(name: "Test", email: "test@example.com")
        )

        #expect(repository.opened.isHeadUnborn == false)
        #expect(try repository.opened.headCommitID() == committed)
        let logged = try TemporaryRepository.git(["log", "-1", "--format=%H %an <%ae> %s"], in: repository.url)
        #expect(logged.trimmingCharacters(in: .whitespacesAndNewlines) == "\(committed) Test <test@example.com> first")
        #expect(try TemporaryRepository.git(["rev-list", "--count", "HEAD"], in: repository.url)
            .trimmingCharacters(in: .whitespacesAndNewlines) == "1")
    }

    @Test("A commit onto an existing branch takes HEAD as its one parent")
    func commitsOntoAnExistingBranch() throws {
        let repository = try TemporaryRepository()
        try repository.write("a.txt", "one\n")
        let first = try repository.commitAll("first")
        try repository.write("b.txt", "two\n")
        try TemporaryRepository.git(["add", "-A"], in: repository.url)
        let tree = try repository.opened.index().writeTree()

        let committed = try repository.opened.commit(
            tree: tree,
            message: "second",
            author: Git2Signature(name: "Test", email: "test@example.com")
        )

        #expect(try repository.opened.headCommitID() == committed)
        let parent = try TemporaryRepository.git(["log", "-1", "--format=%P", committed], in: repository.url)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(parent == first)
        #expect(try TemporaryRepository.git(["rev-list", "--count", "HEAD"], in: repository.url)
            .trimmingCharacters(in: .whitespacesAndNewlines) == "2")
    }

    // MARK: - Deterministic init and commit

    @Test("A freshly initialized repository is named as asked, with an unborn HEAD")
    func initializesWithTheGivenBranch() throws {
        let folder = try TemporaryRepository.makeEmptyFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let repository = try Git2Repository.initialize(at: folder, initialBranch: "main")
        #expect(repository.isHeadUnborn)
        #expect(try repository.currentBranch() == nil)
        #expect(try TemporaryRepository.git(["symbolic-ref", "HEAD"], in: folder)
            .trimmingCharacters(in: .whitespacesAndNewlines) == "refs/heads/main")
    }

    @Test("Two commits of the same tree and date give the same id")
    func datedCommitsAreDeterministic() throws {
        let first = try TemporaryRepository.makeEmptyFolder()
        let second = try TemporaryRepository.makeEmptyFolder()
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }
        let date = Date(timeIntervalSince1970: 1_767_258_000)
        let author = Git2Signature(name: "CodeReview", email: "example@codereview.invalid")

        let ids = try [first, second].map { folder -> String in
            let repository = try Git2Repository.initialize(at: folder, initialBranch: "main")
            try "hello\n".write(to: folder.appending(path: "README.md"), atomically: true, encoding: .utf8)
            let index = try repository.index()
            try index.addFromWorkingTree("README.md")
            try index.write()
            let tree = try index.writeTree()
            return try repository.commit(tree: tree, message: "first\n", author: author, at: date)
        }

        #expect(ids[0] == ids[1])
    }
}
