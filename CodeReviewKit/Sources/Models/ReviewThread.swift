import Foundation

/// One comment thread on the changes under review.
///
/// It arrives on the ``ChangeSet`` beside the files rather than through an endpoint of its own: a
/// new comment moves the pull request, so the poll that keeps the diff live already sees it, and a
/// second read loop is where two implementations of one seam start to drift (ADR-006). A
/// working tree has no threads and answers with none.
public struct ReviewThread: Equatable, Identifiable, Sendable {
    /// The **thread's** id at the host, which is what a reply is addressed to. Deliberately not the
    /// first comment's: the reply takes a thread and rejects a comment.
    public let id: String
    public let path: String
    public let anchor: Anchor
    public let isResolved: Bool
    /// The lines it was written against have changed since, so the host no longer shows it in the
    /// diff either.
    public let isOutdated: Bool
    public let comments: [Comment]

    public init(
        id: String,
        path: String,
        anchor: Anchor,
        isResolved: Bool = false,
        isOutdated: Bool = false,
        comments: [Comment]
    ) {
        self.id = id
        self.path = path
        self.anchor = anchor
        self.isResolved = isResolved
        self.isOutdated = isOutdated
        self.comments = comments
    }

    /// Where the thread hangs. A line carries its side because a thread may hang on a removed one,
    /// which writing — always on the new side — never had to express.
    public enum Anchor: Equatable, Hashable, Sendable {
        /// 1-based, on the side it names.
        case line(Int, side: Side)
        /// The whole file: the host's own fallback for a comment it could not anchor to a line.
        case file
    }

    public enum Side: Equatable, Hashable, Sendable {
        case new
        case old
    }

    public struct Comment: Equatable, Identifiable, Sendable {
        public let id: String
        public let author: String
        public let body: String
        public let createdAt: Date
        /// Part of a review nobody else can see yet — the reviewer's own, or an author's.
        public let isDraft: Bool
        public let isMine: Bool
        /// Set where Claude Code wrote it: these are its words, waiting for the reviewer's verdict.
        public let proposal: Proposal?

        public init(
            id: String,
            author: String,
            body: String,
            createdAt: Date,
            isDraft: Bool = false,
            isMine: Bool = false,
            proposal: Proposal? = nil
        ) {
            self.id = id
            self.author = author
            self.body = body
            self.createdAt = createdAt
            self.isDraft = isDraft
            self.isMine = isMine
            self.proposal = proposal
        }
    }

    /// What Claude Code proposed instead of posting: the reviewer accepts, edits or rejects it, and the host sees
    /// nothing before then (ADR-014). Nested so its `State` cannot collide with a reducer's.
    public struct Proposal: Equatable, Sendable {
        /// Who the words are for: the author, as a comment that goes to the host once accepted, or
        /// the reviewer, as a hint that never leaves the Mac.
        public enum Audience: String, Codable, Equatable, Sendable {
            case developer
            case reviewer
        }

        public enum Priority: String, Codable, Equatable, Sendable {
            case high
            case medium
            case low
        }

        /// `done` is a hint's only; an accepted proposal to the developer leaves the store.
        public enum State: String, Codable, Equatable, Sendable {
            case proposed
            case rejected
            case done
        }

        public let audience: Audience
        public let priority: Priority
        public let state: State
        /// The line text it was anchored by; `nil` for a proposal on the file or a reply.
        public let anchorText: String?
        /// The rows a suggestion replaces, as the review showed them when it was proposed.
        public let original: [String]?

        public init(
            audience: Audience,
            priority: Priority,
            state: State,
            anchorText: String? = nil,
            original: [String]? = nil
        ) {
            self.audience = audience
            self.priority = priority
            self.state = state
            self.anchorText = anchorText
            self.original = original
        }
    }

    /// Something in it is still unsent — what the gutter marker's colour reads: an unpublished comment, a reply to a
    /// published thread included, or a proposal nobody has judged yet.
    public var hasDraftComment: Bool {
        comments.contains { $0.isDraft || $0.proposal?.state == .proposed }
    }

    /// The new-side line a gutter marker may be drawn on, and `nil` for every thread that has no
    /// row in the diff — the removed side, an outdated thread, a file-level one. Such a thread is
    /// listed and counted and given no substitute row, because a substitute row is not the row
    /// (ADR-008).
    public var markableLine: Int? {
        guard !isOutdated, case let .line(line, .new) = anchor else { return nil }
        return line
    }
}
