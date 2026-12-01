import Foundation
import Models
import Sharing
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// The global ignore file granted in Settings, read in isolation beside the search paths ADR-007
/// pins shut. `.serialized`: the grant is `@Shared(.appStorage(...))`, process-wide under test.
@Suite("Working tree global ignore", .serialized, .tags(.globalIgnoreGrant))
struct WorkingTreeGlobalIgnoreTests {
    @Test("Without a granted ignore file, a globally ignored file is part of the review")
    func ungrantedFileIsListed() async throws {
        try await withGlobalIgnoreGrant(nil) {
            try await withTemporaryRepository { repository in
                try repository.commit(["README.md": "# Title\n"])
                try repository.write("noise\n", to: "global-ignore-probe.txt")

                #expect(try await listedPaths(in: repository) == ["global-ignore-probe.txt"])
            }
        }
    }

    @Test("A granted ignore file keeps what it names out of the review")
    func grantedFileHidesMatches() async throws {
        let ignoreFile = try makeIgnoreFile("global-ignore-probe.txt\n**/.probe/settings.local.json\n")
        try await withGlobalIgnoreGrant(WorkingTreeGrants.grantForTesting(ignoreFile)) {
            try await withTemporaryRepository { repository in
                try repository.commit(["README.md": "# Title\n"])
                try repository.write("noise\n", to: "global-ignore-probe.txt")
                try repository.write("{}\n", to: ".probe/settings.local.json")
                try repository.write("new\n", to: "fresh.txt")

                #expect(try await listedPaths(in: repository) == ["fresh.txt"])
            }
        }
    }

    @Test("A granted ignore file never hides a tracked file's changes")
    func trackedFilesStayVisible() async throws {
        let ignoreFile = try makeIgnoreFile("global-ignore-probe.txt\n")
        try await withGlobalIgnoreGrant(WorkingTreeGrants.grantForTesting(ignoreFile)) {
            try await withTemporaryRepository { repository in
                try repository.commit(["global-ignore-probe.txt": "one\n"])
                try repository.write("two\n", to: "global-ignore-probe.txt")

                #expect(try await listedPaths(in: repository) == ["global-ignore-probe.txt"])
            }
        }
    }

    @Test("A granted ignore file that has since gone reads as no rules, not as a failure")
    func missingFileReadsAsNoRules() async throws {
        let ignoreFile = try makeIgnoreFile("global-ignore-probe.txt\n")
        let grant = WorkingTreeGrants.grantForTesting(ignoreFile)
        try FileManager.default.removeItem(at: ignoreFile)
        try await withGlobalIgnoreGrant(grant) {
            try await withTemporaryRepository { repository in
                try repository.commit(["README.md": "# Title\n"])
                try repository.write("noise\n", to: "global-ignore-probe.txt")

                #expect(try await listedPaths(in: repository) == ["global-ignore-probe.txt"])
            }
        }
    }

    private func listedPaths(in repository: TemporaryRepository) async throws -> [String] {
        let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))
        return try await ReviewAdapter.libGit2.changedFiles(review, .default, .all).files.map(\.path)
    }

    private func makeIgnoreFile(_ rules: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "ignore")
        try rules.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    private func withGlobalIgnoreGrant(_ grant: GrantID?, _ body: () async throws -> Void) async throws {
        @Shared(.appStorage("globalIgnoreGrant")) var globalIgnoreGrant: GrantID?
        $globalIgnoreGrant.withLock { $0 = grant }
        defer { $globalIgnoreGrant.withLock { $0 = nil } }
        try await body()
    }
}
