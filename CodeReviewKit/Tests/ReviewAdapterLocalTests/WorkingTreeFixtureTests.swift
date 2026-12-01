import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// Reads a suite of working trees through `.libGit2` — every shape a review has to survive, at
/// every context size it can be asked for.
///
/// **This suite used to hold `.libGit2` against `.localGit` byte for byte, and that oracle is gone
/// with the shell-out** (ADR-007). What is left is what a single implementation can still be
/// held to on its own: every fixture reads without throwing, admits nothing about its answer, comes
/// back the same twice, and survives the JSON `ChangedFile.report(of:)` produces — the interface
/// `ChangedFileCodableTests` pins for hand-built values, checked here against the values a real
/// repository produces. What no longer has a witness is whether the *content* of a fixture's review
/// is right: a hunk heading that drifted, a rename that stopped pairing, a mark the index no longer
/// implies. Those now depend on `WorkingTreeRepositoryTests` and `WorkingTreeIndexTests`, which
/// assert against git's own answer case by case rather than over the whole corpus.
///
/// The fixtures are as much the deliverable as the code: each one is a shape the review is known to
/// have to handle, and they are cheap to keep reading even without the comparison.
@Suite("Working tree fixtures", .tags(.openRepository))
struct WorkingTreeFixtureTests {
    /// Every context size the review can ask for, not just the default: how much unchanged code
    /// surrounds a change is the diff's to decide.
    private static let contexts: [DiffContext] = [.lines(1), .default, .lines(10), .full]

    @Test("Every fixture reads, twice alike, and survives the report's JSON", arguments: WorkingTreeFixture.all)
    func fixturesReadAndRoundTrip(fixture: WorkingTreeFixture) async throws {
        try await withTemporaryRepository { repository in
            let openedURL = try fixture.build(repository)
            let opened = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(openedURL))

            for context in Self.contexts {
                let read = try await ReviewAdapter.libGit2.changedFiles(opened, context, .all)
                // A working tree is read whole every time, so it has nothing to admit about its own
                // answer.
                #expect(read.notice == nil)

                // Read twice: nothing about a working tree changed between the two, so an answer
                // that differs is an ordering the implementation left to chance — which the review
                // would show as files jumping under the cursor.
                let again = try await ReviewAdapter.libGit2.changedFiles(opened, context, .all)
                #expect(again.files == read.files, "\(fixture.name), context \(context): the read is not stable.")

                // The CLI's output is an interface, and a stored comparison is diffed against it —
                // so every shape a real repository produces has to survive the encoder *and* come
                // back from it.
                let json = try ChangedFile.report(of: read.files)
                let decoded = try JSONDecoder().decode([ChangedFile].self, from: json)
                #expect(
                    decoded == read.files,
                    "\(fixture.name), context \(context): the report does not decode back to what it encoded."
                )
            }
        }
    }

    @Test("Reading a review — an unstaged move and all — writes nothing into the repository")
    func readingWritesNothing() async throws {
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

            let objectsBefore = try objectCount(in: repository.root)
            let indexBefore = try Data(contentsOf: repository.root.appending(path: ".git/index"))
            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
            let files = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files

            // The move pairing has to build both sides as git objects to let git's own similarity
            // rule decide. They live in a mempack object database that no repository is behind, so
            // the review renders the move without the working copy gaining a single loose object.
            #expect(files.first?.change == .renamed(from: "notes/client.md"))
            #expect(try objectCount(in: repository.root) == objectsBefore)
            // And the index is left exactly as it was: a read must not interfere with a build, or
            // with a mark that needs the real lock (ADR-009).
            #expect(try Data(contentsOf: repository.root.appending(path: ".git/index")) == indexBefore)
        }
    }

    @Test("A folder that is not a repository is refused, in the app's words and not libgit2's")
    func refusesAFolderThatIsNotARepository() async throws {
        let folder = URL.temporaryDirectory.appending(path: "CodeReviewTests-plain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let refusal = ReviewError.notARepository(path: folder.path(percentEncoded: false))

        // The refusal is part of the answer: it reaches the reviewer as a message, so libgit2's own
        // wording must not leak out.
        await #expect(throws: refusal) {
            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(folder))
            _ = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all)
        }
        // A folder that is not there at all names itself, not whatever lies above it. Compared
        // canonically: the grant store keys — and so labels — every path without its trailing
        // slash (ADR-011), which is not the spelling `directoryHint` gave this one.
        let missing = folder.appending(path: "gone", directoryHint: .isDirectory)
        await #expect(throws: ReviewError.notARepository(path: missing.canonicalPath)) {
            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(missing))
            _ = try await ReviewAdapter.libGit2.changedFiles(review, .default, .all)
        }
    }

    /// Every file under `.git/objects`, loose and packed alike.
    private func objectCount(in root: URL) throws -> Int {
        let objects = root.appending(path: ".git/objects", directoryHint: .isDirectory)
        guard let walk = FileManager.default.enumerator(at: objects, includingPropertiesForKeys: [.isRegularFileKey])
        else { return 0 }
        return walk.compactMap { $0 as? URL }
            .count { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }
}
