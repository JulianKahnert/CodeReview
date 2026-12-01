import Foundation
import Models

/// What the pull-request chrome renders: the list's own admission about itself, and the pull
/// request's own facts. Resolved here rather than in a view body, carrying the *semantic* and never
/// the wording — which one is being said is the state's call, what it says is the view's.

/// Why the file list is not simply every file that differs. A value of its own rather
/// than `ChangeSet.Notice` handed through: the seam's vocabulary stops at the seam, and the banner
/// is handed exactly what it draws.
public enum NoticeContent: Equatable, Hashable, Sendable {
    /// The host withheld part of the list, and how much of it arrived.
    case truncated(shown: Int, total: Int)
    /// The commit the last review was left at is gone, so the whole pull request is shown.
    case incrementalUnavailable
    /// Nothing has been reviewed yet, so there is no baseline to measure "since then" from.
    case noReviewYet
    /// The comments could not be read, so the review is showing the changes without them.
    case commentsUnavailable

    public init(_ notice: ChangeSet.Notice) {
        switch notice {
        case let .truncated(shown, total): self = .truncated(shown: shown, total: total)
        case .incrementalUnavailable: self = .incrementalUnavailable
        case .noReviewYet: self = .noReviewYet
        case .commentsUnavailable: self = .commentsUnavailable
        }
    }
}

/// What the toolbar says about the pull request's own verdict. Three cases and not four, because
/// a decision the host would not answer is a different statement from one it answered with
/// "nobody yet" — absent is not empty (ADR-006).
public enum ReviewDecisionContent: Equatable, Hashable, Sendable {
    /// A read the reviewer is waiting on is in flight.
    case asking
    case decided(PullRequestFacts.ReviewDecision)
    /// The host answered the pull request but not its signals.
    case unread
}

/// The pull request card, resolved: the facts the seam answered with, the address the window title no longer
/// carries, and the description already turned into the text the card lays out.
public struct PullRequestInfoContent: Equatable, Sendable {
    /// `owner/repo #123`. The window is named after the pull request now, so this is where its
    /// address is read.
    public let address: String
    /// Carried whole rather than field by field: the card renders every one of them, and a row it
    /// could not show would be a fact withheld (ADR-006).
    public let facts: PullRequestFacts
    /// The description as basic markdown — emphasis, code, links, and the line breaks between them.
    /// Verbatim where it does not parse: these are the author's words, and showing none of them
    /// because a bracket was unbalanced is worse than showing them plain.
    public let description: AttributedString
    /// How far the reviewer has stepped the description. A count the card spends as a delta, never
    /// an offset: how far a rendered view is scrolled is the view's own state (ADR-008).
    public let scrollSteps: Int

    public init(address: String, facts: PullRequestFacts, scrollSteps: Int) {
        self.address = address
        self.facts = facts
        description = Self.described(facts.body)
        self.scrollSteps = scrollSteps
    }

    /// Inline syntax only, and images are deliberately not fetched: a sandboxed app reaching the
    /// network to render a description would be a second way out of it, and the snapshot of a card
    /// that downloads would not be the same pixels twice (ADR-001).
    private static func described(_ body: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        return (try? AttributedString(markdown: body, options: options)) ?? AttributedString(body)
    }
}
