import ConcurrencyExtras
import Dependencies
import Foundation
import Models
import Testing

@testable import ReviewAdapterGitHub

/// How `--pr` becomes a pull request URL. The parsing halves are pure; the two that are not script
/// `localGitInfo` rather than reading a real repository, and the host lookup arrives as a closure —
/// nothing here needs a token.
@Suite("Pull request resolver")
struct PullRequestResolverTests {
    @Test(
        "Every spelling git accepts for a remote names the same repository",
        arguments: [
            "git@github.com:octo/review.git",
            "git@github.com:octo/review",
            "ssh://git@github.com/octo/review.git",
            "ssh://git@github.com:22/octo/review.git",
            "https://github.com/octo/review.git",
            "https://github.com/octo/review",
            "https://octo:token@github.com/octo/review.git",
            "https://www.github.com/octo/review/",
            "  https://github.com/octo/review\n"
        ]
    )
    func remoteSpellings(remote: String) {
        let parsed = PullRequestLocator.repository(ofRemote: remote)

        #expect(parsed?.owner == "octo")
        #expect(parsed?.repository == "review")
    }

    @Test(
        "A remote this app has no credential for is not guessed at",
        arguments: [
            "git@gitlab.com:octo/review.git",
            "https://github.example.com/octo/review.git",
            "https://github.com/octo",
            "https://github.com/octo/review/extra",
            "not a remote at all",
            ""
        ]
    )
    func foreignRemotes(remote: String) {
        // An enterprise host has an API base and a credential of its own, and guessing either would
        // send a token somewhere it does not belong.
        #expect(PullRequestLocator.repository(ofRemote: remote) == nil)
    }

    @Test("The arguments say which of the three forms was typed")
    func theFormsAreRead() {
        #expect(PullRequestResolver.form(of: ["--pr", "41"]) ==
            PullRequestResolver.Form(wantsPullRequest: true, value: "41", repository: nil))
        #expect(PullRequestResolver.form(of: ["--pr", "https://github.com/octo/review/pull/41"]) ==
            PullRequestResolver.Form(
                wantsPullRequest: true,
                value: "https://github.com/octo/review/pull/41",
                repository: nil
            ))
        // Bare: the next token is another flag, so it is not this one's value.
        #expect(PullRequestResolver.form(of: ["--pr", "--context", "5"]) ==
            PullRequestResolver.Form(wantsPullRequest: true, value: nil, repository: nil))
        #expect(PullRequestResolver.form(of: ["--pr"]) ==
            PullRequestResolver.Form(wantsPullRequest: true, value: nil, repository: nil))
        #expect(PullRequestResolver.form(of: ["--pr", "41", "--repo", "octo/review"]) ==
            PullRequestResolver.Form(wantsPullRequest: true, value: "41", repository: "octo/review"))
        #expect(PullRequestResolver.form(of: ["/some/path", "--context", "5"]) == PullRequestResolver.Form())
    }

    @Test("A pull request URL addresses a review on its own")
    func aURLNeedsNothingElse() async throws {
        let resolved = try await PullRequestResolver.webURL(
            fromArguments: ["--pr", "https://github.com/octo/review/pull/41/files"],
            in: URL(filePath: "/nonexistent")
        )

        // The tab GitHub was on is not part of the identity.
        #expect(resolved?.absoluteString == "https://github.com/octo/review/pull/41")
    }

    @Test("A number plus a named repository needs no git either")
    func aNumberWithARepository() async throws {
        let resolved = try await PullRequestResolver.webURL(
            fromArguments: ["--pr", "41", "--repo", "octo/review"],
            in: URL(filePath: "/nonexistent")
        )

        #expect(resolved?.absoluteString == "https://github.com/octo/review/pull/41")
    }

    @Test("No `--pr` at all is the local form, which is not an error")
    func noPullRequestArgument() async throws {
        #expect(try await PullRequestResolver.request(fromArguments: ["/some/path"], in: URL(filePath: "/")) == nil)
    }

    @Test("A value that addresses nothing is refused as what it is")
    func anUnparseableValue() async throws {
        await #expect(throws: ReviewError.notAPullRequest(url: "not-a-pull-request")) {
            try await PullRequestResolver.request(
                fromArguments: ["--pr", "not-a-pull-request", "--repo", "octo/review"],
                in: URL(filePath: "/")
            )
        }
        await #expect(throws: ReviewError.notAPullRequest(url: "octo")) {
            try await PullRequestResolver.request(
                fromArguments: ["--pr", "41", "--repo", "octo"],
                in: URL(filePath: "/")
            )
        }
    }

    @Test("A number on its own resolves the repository the reviewer is standing in")
    func aNumberResolvesTheOrigin() async throws {
        let resolved = try await withDependencies {
            $0.localGitInfo.remoteURL = { _, _ in "git@github.com:octo/review.git" }
        } operation: {
            try await PullRequestResolver.request(fromArguments: ["--pr", "41"], in: URL(filePath: "/repo"))
        }

        let locator = try #require(PullRequestLocator(owner: "octo", repository: "review", number: 41))
        #expect(resolved == .pullRequest(locator))
    }

    @Test("A bare `--pr` resolves the branch, and the host says which pull request it has")
    func aBarePullRequestResolvesTheBranch() async throws {
        try await withDependencies {
            $0.localGitInfo.remoteURL = { _, _ in "https://github.com/octo/review.git" }
            $0.localGitInfo.currentBranch = { _ in "feature/marks" }
        } operation: {
            let request = try await PullRequestResolver.request(fromArguments: ["--pr"], in: URL(filePath: "/repo"))
            #expect(request == .branch(owner: "octo", repository: "review", branch: "feature/marks"))

            let asked = LockIsolated("")
            let resolved = try await PullRequestResolver.webURL(
                fromArguments: ["--pr"],
                in: URL(filePath: "/repo"),
                findingOpenPullRequest: { owner, name, branch in
                    asked.setValue("\(owner)/\(name):\(branch)")
                    return PullRequestLocator(owner: owner, repository: name, number: 7)?.webURL
                }
            )

            #expect(asked.value == "octo/review:feature/marks")
            #expect(resolved?.absoluteString == "https://github.com/octo/review/pull/7")
        }
    }

    @Test("A branch with no open pull request resolves to nothing, rather than to a wrong one")
    func aBranchWithoutAPullRequest() async throws {
        try await withDependencies {
            $0.localGitInfo.remoteURL = { _, _ in "https://github.com/octo/review.git" }
            $0.localGitInfo.currentBranch = { _ in "main" }
        } operation: {
            let resolved = try await PullRequestResolver.webURL(
                fromArguments: ["--pr"],
                in: URL(filePath: "/repo"),
                findingOpenPullRequest: { _, _, _ in nil }
            )

            #expect(resolved == nil)
        }
    }
}
