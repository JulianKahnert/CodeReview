import Dependencies
import Foundation
import Models
import Sharing
import Testing
import TestSupport

@testable import ReviewAdapterLocal

/// Approving a working tree commits the index — ADR-009 already makes "viewed" = "staged", so
/// the tree at conclude time is exactly the approved set. Every case here clears the manual
/// identity fallback first, so a developer's own `~/.gitconfig` — read nowhere this suite
/// reaches, but the fallback fields are `@Shared(.appStorage(...))` and process-wide under
/// `context == .test` — cannot leak an identity into a case proving there is none.
@Suite("Working tree conclude", .tags(.conclude))
struct WorkingTreeConcludeTests {
    @Test("Approving commits exactly what was staged, with the repository's own identity")
    func approveCommitsStagedContent() async throws {
        try await withIdentityCleared {
            try await withTemporaryRepository { repository in
                try repository.commit(["a.txt": "one\n"])
                try repository.write("two\n", to: "a.txt")
                try repository.git(["add", "-A"])
                let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

                try await ReviewAdapter.libGit2.conclude(review, .approve, "second")

                let committed = try TemporaryRepository.git(
                    ["log", "-1", "--format=%an <%ae> %s"],
                    in: repository.root
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                #expect(committed == "CodeReview Tests <tests@example.com> second")
                let content = try TemporaryRepository.git(["show", "HEAD:a.txt"], in: repository.root)
                #expect(content == "two\n")
            }
        }
    }

    @Test("Approving on an unborn branch makes the repository's first commit")
    func approveOntoAnUnbornBranch() async throws {
        try await withIdentityCleared {
            try await withTemporaryRepository { repository in
                try repository.write("hello\n", to: "README.md")
                try repository.git(["add", "-A"])
                let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

                try await ReviewAdapter.libGit2.conclude(review, .approve, "first")

                #expect(try TemporaryRepository.git(["rev-list", "--count", "HEAD"], in: repository.root)
                    .trimmingCharacters(in: .whitespacesAndNewlines) == "1")
            }
        }
    }

    @Test("Approving a worktree commits into the main repository it shares refs and the object store with")
    func approveOnAWorktree() async throws {
        try await withIdentityCleared {
            try await withTemporaryRepository { repository in
                try repository.commit(["a.txt": "one\n"])
                try repository.git(["worktree", "add", "-b", "side", "side"])
                let side = repository.root.appending(path: "side", directoryHint: .isDirectory)
                try Data("two\n".utf8).write(to: side.appending(path: "a.txt"))
                try repository.git(["-C", "side", "add", "-A"])
                let review = ReviewRef.workingTree(
                    WorkingTreeGrants.grantForTesting(side, supporting: repository.root)
                )

                try await ReviewAdapter.libGit2.conclude(review, .approve, "from the worktree")

                #expect(
                    try TemporaryRepository.git(
                        ["log", "-1", "--format=%s", "refs/heads/side"],
                        in: repository.root
                    ).trimmingCharacters(in: .whitespacesAndNewlines) == "from the worktree"
                )
            }
        }
    }

    @Test("An index with nothing newly staged refuses, naming why")
    func emptyIndexRefuses() async throws {
        try await withIdentityCleared {
            try await withTemporaryRepository { repository in
                try repository.commit(["a.txt": "one\n"])
                let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

                await #expect(throws: ReviewError.concludeRefused(reason: "nothing is marked viewed.")) {
                    try await ReviewAdapter.libGit2.conclude(review, .approve, "message")
                }
            }
        }
    }

    @Test("A conflicted path refuses, naming it, rather than committing around it")
    func conflictRefuses() async throws {
        try await withIdentityCleared {
            try await withTemporaryRepository { repository in
                try repository.commit(["a.txt": "one\n"])
                try repository.git(["checkout", "-b", "side"])
                try repository.write("two\n", to: "a.txt")
                try repository.git(["add", "-A"])
                try repository.git(["commit", "-m", "side"])
                try repository.git(["checkout", "main"])
                try repository.write("three\n", to: "a.txt")
                try repository.git(["add", "-A"])
                try repository.git(["commit", "-m", "main"])
                try? repository.git(["merge", "side"])
                let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

                await #expect(throws: ReviewError.concludeRefused(reason: "\u{2018}a.txt\u{2019} is still conflicted.")) {
                    try await ReviewAdapter.libGit2.conclude(review, .approve, "message")
                }

                // The refusal reads the conflict; it must not act on it. The unmerged entry
                // is still there and HEAD has not moved past the failed merge's own two commits.
                let stillUnmerged = try TemporaryRepository.git(
                    ["diff", "--name-only", "--diff-filter=U"],
                    in: repository.root
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                #expect(stillUnmerged == "a.txt")
                #expect(try TemporaryRepository.git(["rev-list", "--count", "HEAD"], in: repository.root)
                    .trimmingCharacters(in: .whitespacesAndNewlines) == "2")
            }
        }
    }

    @Test("An empty message refuses before anything is written")
    func emptyMessageRefuses() async throws {
        try await withIdentityCleared {
            try await withTemporaryRepository { repository in
                try repository.commit(["a.txt": "one\n"])
                try repository.write("two\n", to: "a.txt")
                try repository.git(["add", "-A"])
                let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

                await #expect(throws: ReviewError.concludeRefused(reason: "the message is empty.")) {
                    try await ReviewAdapter.libGit2.conclude(review, .approve, "   ")
                }

                // Untouched: HEAD still names the one commit `commit(_:)` made.
                #expect(try TemporaryRepository.git(["rev-list", "--count", "HEAD"], in: repository.root)
                    .trimmingCharacters(in: .whitespacesAndNewlines) == "1")
            }
        }
    }

    @Test("No identity anywhere in the chain refuses, pointing at Settings")
    func noIdentityRefuses() async throws {
        try await withIdentityCleared {
            try await withTemporaryRepository { repository in
                try repository.git(["config", "--unset", "user.name"])
                try repository.git(["config", "--unset", "user.email"])
                try repository.write("one\n", to: "a.txt")
                try repository.git(["add", "-A"])
                let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

                await #expect(throws: ReviewError.concludeRefused(
                    reason: "no identity is granted or set \u{2014} add one in Settings \u{25b8} Commit Identity."
                )) {
                    try await ReviewAdapter.libGit2.conclude(review, .approve, "message")
                }
            }
        }
    }

    @Test("The manual Name and Email fields commit when nothing else names an identity")
    func manualFieldsAreTheLastResort() async throws {
        try await withTemporaryRepository { repository in
            try repository.git(["config", "--unset", "user.name"])
            try repository.git(["config", "--unset", "user.email"])
            try repository.write("one\n", to: "a.txt")
            try repository.git(["add", "-A"])
            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

            @Shared(.appStorage("gitConfigGrant")) var gitConfigGrant: GrantID?
            @Shared(.appStorage("authorName")) var authorName = ""
            @Shared(.appStorage("authorEmail")) var authorEmail = ""
            $gitConfigGrant.withLock { $0 = nil }
            $authorName.withLock { $0 = "Manual Reviewer" }
            $authorEmail.withLock { $0 = "manual@example.com" }
            defer {
                $authorName.withLock { $0 = "" }
                $authorEmail.withLock { $0 = "" }
            }

            try await ReviewAdapter.libGit2.conclude(review, .approve, "manual identity")

            let committed = try TemporaryRepository.git(
                ["log", "-1", "--format=%an <%ae>"],
                in: repository.root
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(committed == "Manual Reviewer <manual@example.com>")
        }
    }

    @Test("The repository's own config wins over the Settings fields, not just over their absence")
    func repositoryConfigOutranksSettingsFields() async throws {
        try await withTemporaryRepository { repository in
            try repository.write("one\n", to: "a.txt")
            try repository.git(["add", "-A"])
            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

            @Shared(.appStorage("gitConfigGrant")) var gitConfigGrant: GrantID?
            @Shared(.appStorage("authorName")) var authorName = ""
            @Shared(.appStorage("authorEmail")) var authorEmail = ""
            $gitConfigGrant.withLock { $0 = nil }
            $authorName.withLock { $0 = "Settings Person" }
            $authorEmail.withLock { $0 = "settings@example.com" }
            defer {
                $authorName.withLock { $0 = "" }
                $authorEmail.withLock { $0 = "" }
            }

            try await ReviewAdapter.libGit2.conclude(review, .approve, "repo config wins")

            let committed = try TemporaryRepository.git(
                ["log", "-1", "--format=%an <%ae>"],
                in: repository.root
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(committed == "CodeReview Tests <tests@example.com>")
        }
    }

    /// The chain's middle link, end to end: a real file granted through the live
    /// `grantDirectly` — a genuine bookmark, minted and resolved exactly as the app would, not a
    /// stored path read straight off disk. Repo config is unset so this is the file-versus-Settings
    /// question in isolation, not a repeat of the repo-wins case above.
    @Test("A granted gitconfig file outranks the Settings fields, read through its resolved bookmark")
    func grantedGitConfigOutranksSettingsFields() async throws {
        try await withTemporaryRepository { repository in
            try repository.git(["config", "--unset", "user.name"])
            try repository.git(["config", "--unset", "user.email"])
            try repository.write("one\n", to: "a.txt")
            try repository.git(["add", "-A"])
            let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository.root))

            let configFile = URL.temporaryDirectory
                .appending(path: "WorkingTreeConcludeTests-\(UUID().uuidString).gitconfig")
            defer { try? FileManager.default.removeItem(at: configFile) }
            let configPath = configFile.path(percentEncoded: false)
            try TemporaryRepository.git(["config", "--file", configPath, "user.name", "File Person"], in: repository.root)
            try TemporaryRepository.git(
                ["config", "--file", configPath, "user.email", "file@example.com"],
                in: repository.root
            )
            let grant = try #require(await WorkingTreeGrants.liveValue.grantDirectly(configFile))

            @Shared(.appStorage("gitConfigGrant")) var gitConfigGrant: GrantID?
            @Shared(.appStorage("authorName")) var authorName = ""
            @Shared(.appStorage("authorEmail")) var authorEmail = ""
            $gitConfigGrant.withLock { $0 = grant }
            $authorName.withLock { $0 = "Settings Person" }
            $authorEmail.withLock { $0 = "settings@example.com" }
            defer {
                $gitConfigGrant.withLock { $0 = nil }
                $authorName.withLock { $0 = "" }
                $authorEmail.withLock { $0 = "" }
            }

            try await ReviewAdapter.libGit2.conclude(review, .approve, "gitconfig file wins")

            let committed = try TemporaryRepository.git(
                ["log", "-1", "--format=%an <%ae>"],
                in: repository.root
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(committed == "File Person <file@example.com>")
        }
    }

    /// Clears the manual fallback fields for the duration of `body`, restoring them afterward —
    /// they are process-wide `@Shared(.appStorage(...))` under `context == .test`, so a case
    /// proving there is *no* identity anywhere must not see a stray one another test left behind.
    private func withIdentityCleared(_ body: () async throws -> Void) async throws {
        @Shared(.appStorage("gitConfigGrant")) var gitConfigGrant: GrantID?
        @Shared(.appStorage("authorName")) var authorName = ""
        @Shared(.appStorage("authorEmail")) var authorEmail = ""
        let previousGrant = gitConfigGrant
        let previousName = authorName
        let previousEmail = authorEmail
        $gitConfigGrant.withLock { $0 = nil }
        $authorName.withLock { $0 = "" }
        $authorEmail.withLock { $0 = "" }
        defer {
            $gitConfigGrant.withLock { $0 = previousGrant }
            $authorName.withLock { $0 = previousName }
            $authorEmail.withLock { $0 = previousEmail }
        }
        try await body()
    }
}
