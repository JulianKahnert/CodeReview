import Dependencies
import DependenciesMacros
import Foundation

/// How a tool call from Claude Code reaches the one window that shows its review: each window subscribes with it,
/// or with `nil` on the chooser where `review_open` lands, so a reducer stays the only writer of review state (ADR-014).
@DependencyClient
public struct MCPBridge: Sendable {
    public var requests: @Sendable (_ showing: ReviewRef?) -> AsyncStream<MCPRequest> = { _ in .finished }
}

extension MCPBridge: TestDependencyKey {
    public static let testValue = Self()
    public static let previewValue = Self(requests: { _ in .finished })
}

extension DependencyValues {
    public var mcpBridge: MCPBridge {
        get { self[MCPBridge.self] }
        set { self[MCPBridge.self] = newValue }
    }
}

/// One call addressed to a review, with the way back to the tool call waiting for its answer; for `open` and
/// `openWindow` the review is the pull request to open, which no window shows yet.
public struct MCPRequest: Sendable {
    public let review: ReviewRef
    public let call: MCPCall
    private let reply: @Sendable (MCPAnswer) -> Void

    public init(review: ReviewRef, call: MCPCall, reply: @escaping @Sendable (MCPAnswer) -> Void) {
        self.review = review
        self.call = call
        self.reply = reply
    }

    /// The first answer wins; the server drops a later one.
    public func answer(_ answer: MCPAnswer) {
        reply(answer)
    }
}

public enum MCPCall: Equatable, Sendable {
    case describe
    case listChanges
    case listComments(path: String?)
    case addProposal(MCPProposalDraft)
    case updateProposal(id: String, body: String)
    case removeProposal(id: String)
    /// Asked of a window on the chooser: take this pull request.
    case open
    /// Asked of any window: open a new one, which starts on the chooser.
    case openWindow
}

/// A proposal as Claude Code wrote it, before the review has judged where it anchors.
public struct MCPProposalDraft: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        /// `text` is the line's exact text, which is what keeps the proposal off the wrong line.
        case line(Int, text: String, endLine: Int?)
        case file
        case reply(threadID: String)
    }

    public let path: String
    public let target: Target
    public let body: String
    public let audience: ReviewThread.Proposal.Audience
    public let priority: ReviewThread.Proposal.Priority
    /// The replacement for the anchored lines; `[]` deletes them.
    public let suggestion: [String]?
    /// The head commit Claude Code read the line at.
    public let head: String?

    public init(
        path: String,
        target: Target,
        body: String,
        audience: ReviewThread.Proposal.Audience,
        priority: ReviewThread.Proposal.Priority,
        suggestion: [String]? = nil,
        head: String? = nil
    ) {
        self.path = path
        self.target = target
        self.body = body
        self.audience = audience
        self.priority = priority
        self.suggestion = suggestion
        self.head = head
    }
}

/// What a window answers with: plain values, so JSON stays the server's business.
public enum MCPAnswer: Equatable, Sendable {
    case described(MCPReviewSummary)
    case changes(MCPChangesSummary)
    case comments(MCPCommentsSummary)
    case added(MCPAddReceipt)
    case updated(id: String)
    case removed(id: String)
    /// A window took an `open` or an `openWindow` call.
    case accepted
    /// A sentence Claude Code can act on.
    case refused(String)
}

public struct MCPReviewSummary: Equatable, Sendable {
    public let review: ReviewRef
    public let title: String?
    public let head: String?

    public init(review: ReviewRef, title: String?, head: String?) {
        self.review = review
        self.title = title
        self.head = head
    }
}

public struct MCPChangesSummary: Equatable, Sendable {
    public struct Truncation: Equatable, Sendable {
        public let shown: Int
        public let total: Int

        public init(shown: Int, total: Int) {
            self.shown = shown
            self.total = total
        }
    }

    public let head: String?
    public let range: DiffRange
    public let truncated: Truncation?
    public let files: [MCPChangedFile]

    public init(head: String?, range: DiffRange, truncated: Truncation?, files: [MCPChangedFile]) {
        self.head = head
        self.range = range
        self.truncated = truncated
        self.files = files
    }
}

public struct MCPChangedFile: Equatable, Sendable {
    public let path: String
    public let change: FileChange
    public let isViewed: Bool
    /// The new-side lines each hunk shows, first to last — the only lines a proposal can anchor to.
    public let lineSpans: [ClosedRange<Int>]

    public init(path: String, change: FileChange, isViewed: Bool, lineSpans: [ClosedRange<Int>]) {
        self.path = path
        self.change = change
        self.isViewed = isViewed
        self.lineSpans = lineSpans
    }
}

public struct MCPCommentsSummary: Equatable, Sendable {
    public let threads: [ReviewThread]
    public let proposals: [MCPProposalSummary]

    public init(threads: [ReviewThread], proposals: [MCPProposalSummary]) {
        self.threads = threads
        self.proposals = proposals
    }
}

public struct MCPProposalSummary: Equatable, Sendable {
    public let id: String
    public let path: String
    public let line: Int?
    public let lineText: String?
    /// The thread a reply answers.
    public let replyTo: String?
    public let audience: ReviewThread.Proposal.Audience
    public let priority: ReviewThread.Proposal.Priority
    public let state: ReviewThread.Proposal.State
    public let body: String
    public let suggestion: [String]?
    public let isOutdated: Bool

    public init(
        id: String,
        path: String,
        line: Int?,
        lineText: String?,
        replyTo: String?,
        audience: ReviewThread.Proposal.Audience,
        priority: ReviewThread.Proposal.Priority,
        state: ReviewThread.Proposal.State,
        body: String,
        suggestion: [String]?,
        isOutdated: Bool
    ) {
        self.id = id
        self.path = path
        self.line = line
        self.lineText = lineText
        self.replyTo = replyTo
        self.audience = audience
        self.priority = priority
        self.state = state
        self.body = body
        self.suggestion = suggestion
        self.isOutdated = isOutdated
    }
}

public struct MCPAddReceipt: Equatable, Sendable {
    public let id: String
    public let line: Int?
    /// The line Claude Code named, when the text was found on another one within reach.
    public let movedFrom: Int?
    public let head: String?

    public init(id: String, line: Int?, movedFrom: Int?, head: String?) {
        self.id = id
        self.line = line
        self.movedFrom = movedFrom
        self.head = head
    }
}
