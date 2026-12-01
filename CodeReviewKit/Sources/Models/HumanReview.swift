import Foundation

/// The human review (GLOSSARY.md) of a pull request and the person who left it — never a bot, and
/// never the pull request's own author.
public struct HumanReview: Equatable, Sendable {
    /// Strongest first.
    public enum Verdict: Equatable, Sendable, CaseIterable {
        case changesRequested
        case approved
        case commented
    }

    public let verdict: Verdict
    public let author: String

    public init(_ verdict: Verdict, by author: String) {
        self.verdict = verdict
        self.author = author
    }
}
