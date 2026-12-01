import Dependencies
import Foundation
import Models
import OSLog

private let logger = Logger(subsystem: "de.JulianKahnert.CodeReview", category: "ReviewRequests")

extension ReviewRequests: DependencyKey {
    public static let liveValue = Self(
        reviewRequests: {
            @Dependency(\.gitHubTokenStore) var tokenStore
            return await reviewRequests(
                token: tokenStore.read,
                asking: { try await GitHubAPI.reviewRequests(token: $0) }
            )
        },
        ownPullRequests: {
            @Dependency(\.gitHubTokenStore) var tokenStore
            return await ownPullRequests(
                token: tokenStore.read,
                asking: { try await GitHubAPI.ownPullRequests(token: $0) }
            )
        },
        states: { pullRequests in
            @Dependency(\.gitHubTokenStore) var tokenStore
            return await states(of: pullRequests, token: tokenStore.read, asking: batchedPullRequestFacts)
        },
        facts: { pullRequest in
            @Dependency(\.gitHubTokenStore) var tokenStore
            return await facts(of: pullRequest, token: tokenStore.read, asking: pullRequestFacts)
        }
    )

    /// The REST half alone: title and state both live there, and the GraphQL round trip beside it
    /// would double the wait before the card fills in.
    private static func pullRequestFacts(locator: PullRequestLocator, token: String) async throws -> PullRequestFacts? {
        try await GitHubAPI(locator: locator, token: token).pullRequest().pullRequest?.facts(signals: nil)
    }

    /// The chooser's rows, all in the one GraphQL request `GitHubAPI.facts(for:)` builds — REST has
    /// no batch endpoint that answers for an arbitrary list of pull requests across repositories.
    private static func batchedPullRequestFacts(
        locators: [PullRequestLocator],
        token: String
    ) async throws -> [PullRequestFacts?] {
        try await GitHubAPI.facts(for: locators, token: token)
    }
}

extension ReviewRequests {
    /// The fail-soft rule alone, testable without a Keychain or a host. No token, no network, a
    /// spent rate limit and a refusal all resolve to `nil` — no section at all, so this layer never
    /// distinguishes one failure from another (`Models.ReviewRequests.reviewRequests`).
    static func reviewRequests(
        token: @Sendable () throws -> String?,
        asking ask: @Sendable (String) async throws -> [ReviewRequest]
    ) async -> [ReviewRequest]? {
        await failSoft(token: token, asking: ask)
    }

    /// `reviewRequests`' fail-soft rule, for the reviewer's own pull requests.
    static func ownPullRequests(
        token: @Sendable () throws -> String?,
        asking ask: @Sendable (String) async throws -> [OwnPullRequest]
    ) async -> [OwnPullRequest]? {
        await failSoft(token: token, asking: ask)
    }

    private static func failSoft<Row>(
        token: @Sendable () throws -> String?,
        asking ask: @Sendable (String) async throws -> [Row]
    ) async -> [Row]? {
        do {
            guard let token = try token(), !token.isEmpty else { return nil }
            return try await ask(token)
        } catch {
            logger.warning("Account search failed, listing nothing: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// One row's full facts per URL the host actually answered about — a row it refused, or one
    /// that does not address a pull request at all, is simply missing from the result, which is
    /// what leaves that row's look untouched (`Models.ReviewRequests.states`). One batched call for
    /// every row at once, so a refusal is all-or-nothing rather than row by row.
    static func states(
        of pullRequests: [URL],
        token: @Sendable () throws -> String?,
        asking ask: @Sendable ([PullRequestLocator], String) async throws -> [PullRequestFacts?]
    ) async -> [URL: PullRequestFacts] {
        guard let token = try? token(), !token.isEmpty else { return [:] }
        let rows = pullRequests.compactMap { url in PullRequestLocator(url: url).map { (url: url, locator: $0) } }
        guard !rows.isEmpty else { return [:] }
        guard let answers = try? await ask(rows.map(\.locator), token) else { return [:] }
        var facts: [URL: PullRequestFacts] = [:]
        for (row, answer) in zip(rows, answers) {
            if let answer { facts[row.url] = answer }
        }
        return facts
    }

    /// Everything the clipboard offer's card can say about one pull request, fail-soft the same
    /// way `waiting` is: no token, no network, a spent rate limit, a refusal, or an address that is
    /// not a pull request at all are all `nil` (`Models.ReviewRequests.facts`).
    static func facts(
        of pullRequest: URL,
        token: @Sendable () throws -> String?,
        asking ask: @Sendable (PullRequestLocator, String) async throws -> PullRequestFacts?
    ) async -> PullRequestFacts? {
        guard let token = try? token(), !token.isEmpty else { return nil }
        guard let locator = PullRequestLocator(url: pullRequest) else { return nil }
        return try? await ask(locator, token)
    }
}
