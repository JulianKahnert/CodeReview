import Foundation
import Models
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// `LocalGitInfo.liveValue` against a real repository — the one place `LibGit2.remoteURL`/
/// `.currentBranch` are still exercised, now that `PullRequestResolverTests` scripts the client
/// instead of reading git itself.
@Suite("Local git info")
struct LocalGitInfoTests {
    @Test("origin's address and the checked-out branch are read from a real repository")
    func remoteAndBranchAreReadFromTheRepository() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\n"])
            try repository.git(["remote", "add", "origin", "https://github.com/octo/review.git"])
            try repository.git(["checkout", "-b", "widen-context"])

            let info = LocalGitInfo.liveValue
            let remote = try await info.remoteURL("origin", repository.root)
            let branch = try await info.currentBranch(repository.root)

            #expect(remote == "https://github.com/octo/review.git")
            #expect(branch == "widen-context")
        }
    }

    @Test("Neither answers anything the repository does not have")
    func absentRemoteAndDetachedHeadAnswerNil() async throws {
        try await withTemporaryRepository { repository in
            try repository.commit(["a.txt": "one\n"])
            try repository.git(["checkout", "--detach"])

            let info = LocalGitInfo.liveValue

            #expect(try await info.remoteURL("origin", repository.root) == nil)
            #expect(try await info.currentBranch(repository.root) == nil)
        }
    }
}
