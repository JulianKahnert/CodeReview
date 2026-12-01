import Dependencies
import DependenciesMacros
import Foundation

/// The reviewer's review requests and own pull requests. Its own client because `ReviewAdapter`
/// is addressed by one review and this is asked when there is none.
@DependencyClient
public struct ReviewRequests: Sendable {
    /// Newest first. Cannot fail by design: `nil` covers no token, no network, a spent rate limit
    /// and a refusal alike, and `[]` is an answer — nobody has asked.
    public var reviewRequests: @Sendable () async -> [ReviewRequest]? = { nil }
    /// The reviewer's own open pull requests, every one of them. Fail-soft like `reviewRequests`:
    /// `nil` is every refusal, `[]` an answer.
    public var ownPullRequests: @Sendable () async -> [OwnPullRequest]? = { nil }
    /// Everything the chooser's own pull-request rows can say about themselves — the colour and
    /// the title, from the one read both need. Fail-soft the same way: a row missing from the
    /// answer keeps the look it has always had.
    public var states: @Sendable ([URL]) async -> [URL: PullRequestFacts] = { _ in [:] }
    /// Everything the clipboard offer's card can say about one pull request. Fail-soft like its
    /// neighbours: `nil` covers no token, no network, a spent rate limit and a refusal alike.
    public var facts: @Sendable (URL) async -> PullRequestFacts?
}

/// Unimplemented, so a test that reaches the host without scripting it fails loudly rather than
/// searching the developer's own account.
extension ReviewRequests: TestDependencyKey {
    public static let testValue = Self()
    public static let previewValue = Self(reviewRequests: { nil }, ownPullRequests: { nil }, states: { _ in [:] }, facts: { _ in nil })
}

extension DependencyValues {
    public var reviewRequests: ReviewRequests {
        get { self[ReviewRequests.self] }
        set { self[ReviewRequests.self] = newValue }
    }
}
