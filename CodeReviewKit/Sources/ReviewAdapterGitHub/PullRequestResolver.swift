import Dependencies
import Foundation
import Models

/// How `--pr 41`, `--pr <url>` and a bare `--pr` all become the one thing the seam is addressed by:
/// the pull request's web URL.
///
/// Below the seam, and deliberately: resolving `origin` and the current branch is git, and nothing
/// above the seam may run git (the one architectural rule). The app reaches the same resolution for
/// its launch arguments, which is why this is a value-returning helper rather than a corner of the
/// command-line tool.
public enum PullRequestResolver {
    /// What the arguments address, before anything is asked of the host.
    public enum Request: Equatable, Sendable {
        case pullRequest(PullRequestLocator)
        /// A branch, whose open pull request only the host can name.
        case branch(owner: String, repository: String, branch: String)
    }

    /// `nil` when there is no `--pr` at all — which is the local-repository form, and not an error.
    public static func request(fromArguments arguments: [String], in directory: URL) async throws -> Request? {
        let form = form(of: arguments)
        guard form.wantsPullRequest else { return nil }

        guard let value = form.value else {
            let origin = try await origin(form.repository, in: directory)
            return .branch(
                owner: origin.owner,
                repository: origin.repository,
                branch: try await currentBranch(in: directory)
            )
        }

        // A URL addresses a pull request on its own; a number needs the repository the reviewer is
        // standing in — or the one they named.
        if let number = Int(value) {
            let origin = try await origin(form.repository, in: directory)
            guard let locator = PullRequestLocator(
                owner: origin.owner,
                repository: origin.repository,
                number: number
            ) else {
                throw ReviewError.notAPullRequest(url: "\(origin.owner)/\(origin.repository)#\(number)")
            }
            return .pullRequest(locator)
        }
        guard let url = URL(string: value), let locator = PullRequestLocator(url: url) else {
            throw ReviewError.notAPullRequest(url: value)
        }
        return .pullRequest(locator)
    }

    /// The same resolution, all the way to a URL: the branch form asks the host which open pull
    /// request the branch has.
    public static func webURL(fromArguments arguments: [String], in directory: URL) async throws -> URL? {
        try await webURL(fromArguments: arguments, in: directory, findingOpenPullRequest: openPullRequest)
    }

    /// The lookup arrives as a closure so the branch form can be tested without a host — and without
    /// a token.
    static func webURL(
        fromArguments arguments: [String],
        in directory: URL,
        findingOpenPullRequest find: @Sendable (_ owner: String, _ repository: String, _ branch: String) async throws -> URL?
    ) async throws -> URL? {
        switch try await request(fromArguments: arguments, in: directory) {
        case nil:
            return nil

        case let .pullRequest(locator):
            return locator.webURL

        case let .branch(owner, repository, branch):
            return try await find(owner, repository, branch)
        }
    }

    // MARK: - The arguments themselves

    /// `--pr` and `--repo` as they were typed, with nothing resolved. Pure, so every form is a unit
    /// test rather than a repository plus a host.
    struct Form: Equatable, Sendable {
        var wantsPullRequest = false
        /// The token after `--pr`, or `nil` for the bare form. A value starting with `-` is the next
        /// flag rather than this one's value.
        var value: String?
        /// `owner/name`, as `--repo` gave it.
        var repository: String?
    }

    static func form(of arguments: [String]) -> Form {
        var form = Form()
        var index = arguments.startIndex
        while index < arguments.endIndex {
            let argument = arguments[index]
            index += 1
            switch argument {
            case "--pr":
                form.wantsPullRequest = true
                if index < arguments.endIndex, !arguments[index].hasPrefix("-") {
                    form.value = arguments[index]
                    index += 1
                }

            case "--repo":
                if index < arguments.endIndex, !arguments[index].hasPrefix("-") {
                    form.repository = arguments[index]
                    index += 1
                }

            default:
                continue
            }
        }
        return form
    }

    // MARK: - What git knows

    private static func origin(
        _ named: String?,
        in directory: URL
    ) async throws -> (owner: String, repository: String) {
        if let named {
            guard let parsed = PullRequestLocator.repository(ofRemote: "github.com/\(named)") else {
                throw ReviewError.notAPullRequest(url: named)
            }
            return parsed
        }
        @Dependency(\.localGitInfo) var localGitInfo
        let remote = try await localGitInfo.remoteURL("origin", directory) ?? ""
        guard let parsed = PullRequestLocator.repository(ofRemote: remote) else {
            throw ReviewError.notAPullRequest(url: remote.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return parsed
    }

    static func currentBranch(in directory: URL) async throws -> String {
        @Dependency(\.localGitInfo) var localGitInfo
        // A detached head has no branch a pull request could be found by, and neither has a
        // repository with no commits yet.
        guard let branch = try await localGitInfo.currentBranch(directory), !branch.isEmpty else {
            throw ReviewError.notARepository(path: directory.path(percentEncoded: false))
        }
        return branch
    }

    /// The branch's open pull request. This runs *before* there is a pull request to address, and the
    /// endpoint it uses — `GET /pulls?head=owner:branch` — is about the repository rather than about a
    /// number, so the locator built here carries a placeholder one that nothing on this path reads.
    private static func openPullRequest(owner: String, repository: String, branch: String) async throws -> URL? {
        guard let placeholder = PullRequestLocator(owner: owner, repository: repository, number: 1) else {
            throw ReviewError.notAPullRequest(url: "\(owner)/\(repository)")
        }
        @Dependency(\.gitHubTokenStore) var tokenStore
        guard let token = try tokenStore.read(), !token.isEmpty else {
            throw ReviewError.unauthorized(host: PullRequestLocator.host)
        }
        let open = try await GitHubAPI(locator: placeholder, token: token)
            .openPullRequests(head: "\(owner):\(branch)")
        guard let first = open.first else { return nil }
        return PullRequestLocator(owner: owner, repository: repository, number: first.number)?.webURL
    }
}
