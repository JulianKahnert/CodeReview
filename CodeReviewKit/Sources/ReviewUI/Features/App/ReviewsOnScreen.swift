import ComposableArchitecture
import Models

/// Which reviews are on screen right now, counted rather than listed: one key per `ReviewRef` —
/// the canonical identity a `GrantID` or a `PullRequestLocator` already is — its value the number
/// of windows holding it, so the same pull request open in two windows is one entry whose count is
/// two, exactly as its grant is held twice (ADR-011).
struct ReviewsOnScreen: Equatable, Sendable {
    private var counts: [ReviewRef: Int] = [:]

    mutating func hold(_ review: ReviewRef) {
        counts[review, default: 0] += 1
    }

    mutating func release(_ review: ReviewRef) {
        guard let count = counts[review] else { return }
        // Removed rather than left at zero, so a review nobody holds can never keep answering
        // `holds` for the rest of the session.
        counts[review] = count > 1 ? count - 1 : nil
    }

    func holds(_ review: ReviewRef) -> Bool {
        counts[review] != nil
    }
}

extension SharedKey where Self == InMemoryKey<ReviewsOnScreen> {
    /// In memory and not on disk: what is on screen dies with the process by definition.
    static var reviewsOnScreen: Self { .inMemory("reviewsOnScreen") }
}
