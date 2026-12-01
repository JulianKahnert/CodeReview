import Foundation
import Git2
import Models
import Testing

@testable import ReviewAdapterLocal

/// `LibGit2.createExampleRepo(at:)`: the same tree, commit id and changes on every machine and
/// every click, since that is what lets a reviewer trust two clicks land on the same review.
@Suite("Example repository", .tags(.exampleRepository))
struct ExampleRepositoryTests {
    /// Pinned from a real run of `createExampleRepo(at:)`: the same tree, author, date and offset
    /// give libgit2 the same commit id every time.
    private static let pinnedCommitID = "1e9e3c0a21493c072536d144f7256b12d376c164"

    @Test("HEAD lands on main, at the pinned commit")
    func headIsOnMainAtThePinnedCommit() async throws {
        try await withExampleRepository { url in
            let repository = try Git2Repository.open(at: url)
            #expect(try repository.currentBranch() == "main")
            #expect(try repository.headCommitID() == Self.pinnedCommitID)
        }
    }

    @Test("Nothing is staged: the index equals HEAD's tree")
    func indexEqualsHeadTree() async throws {
        try await withExampleRepository { url in
            let repository = try Git2Repository.open(at: url)
            let index = try repository.index()
            let head = try #require(try repository.headTree())
            #expect(try index.writeTree() == head.id)
        }
    }

    @Test("The working tree reports exactly the eight changes the layout describes")
    func reportsTheLayoutsChanges() async throws {
        try await withExampleRepository { url in
            let changes = try await LibGit2.changedFiles(in: url, context: .default)
            let byPath = Dictionary(uniqueKeysWithValues: changes.map { ($0.path, $0) })

            #expect(changes.count == 8)
            #expect(byPath["README.md"]?.change == .modified)
            #expect(byPath["Sources/Ordering/Domain/Order.swift"]?.change == .modified)
            #expect(byPath["Sources/Ordering/Application/PlaceOrderService.swift"]?.change == .modified)
            #expect(byPath["Sources/Ordering/Legacy/OrderValidator.swift"]?.change == .deleted)
            #expect(byPath["Sources/Ordering/Domain/Specifications/OrderSpecification.swift"]?.change == .added)
            #expect(byPath["Tests/OrderingTests/OrderTests.swift"]?.change == .added)

            let pureMove = byPath["Sources/Ordering/Domain/Customer/CustomerID.swift"]
            #expect(pureMove?.change == .renamed(from: "Sources/Ordering/Domain/CustomerID.swift"))
            #expect(pureMove?.diff == .text([]))

            let editedMove = byPath["Sources/Ordering/Infrastructure/Persistence/InMemoryOrders.swift"]
            #expect(
                editedMove?.change
                    == .renamed(from: "Sources/Ordering/Infrastructure/InMemoryOrderRepository.swift")
            )
            #expect(editedMove?.hunks.isEmpty == false)
        }
    }

    @Test("A second build gives the same commit id and the same changes")
    func aSecondBuildIsIdentical() async throws {
        try await withExampleRepository { url in
            let firstID = try Git2Repository.open(at: url).headCommitID()
            let firstChanges = try await LibGit2.changedFiles(in: url, context: .default)

            try await LibGit2.createExampleRepo(at: url)

            let secondID = try Git2Repository.open(at: url).headCommitID()
            let secondChanges = try await LibGit2.changedFiles(in: url, context: .default)

            #expect(firstID == secondID)
            #expect(firstChanges == secondChanges)
        }
    }

    @Test("A Finder .DS_Store anywhere in the tree never reaches the commit")
    func dotfilesAreExcludedAtAnyDepth() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "ExampleRepositoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        try write("hello", to: folder.appending(path: "README.md"))
        try write("hello", to: folder.appending(path: "Sources/Ordering/Order.swift"))
        try write("junk", to: folder.appending(path: ".DS_Store"))
        try write("junk", to: folder.appending(path: "Sources/.DS_Store"))
        try write("ref: refs/heads/main", to: folder.appending(path: ".git/HEAD"))

        let paths = try LibGit2.relativeFilePaths(under: folder)
        #expect(paths == ["README.md", "Sources/Ordering/Order.swift"])
    }
}

private func write(_ contents: String, to file: URL) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try contents.write(to: file, atomically: true, encoding: .utf8)
}

/// Builds the example repository at a throwaway path and removes it when the test body returns.
private func withExampleRepository(_ body: (URL) async throws -> Void) async throws {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "ExampleRepositoryTests-\(UUID().uuidString)")
    try await LibGit2.createExampleRepo(at: url)
    defer { try? FileManager.default.removeItem(at: url) }
    try await body(url)
}
