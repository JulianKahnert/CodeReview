import Foundation
import Models

/// What the comment popover renders, resolved here rather than in a view body: the
/// entries in the order they are read and walked, each already carrying its chip and its selection,
/// and the draft over them. No prose — every word the card shows is a naming decision and stays in
/// the view layer.
public struct CommentContent: Equatable, Sendable {
    public let entries: [Entry]
    /// The comment that has left for the host and is not on the pull request yet, rendered after the
    /// entries so the reviewer's sentence stays on screen while it travels.
    public let pending: Pending?
    public let draft: Draft?

    public init(entries: [Entry], pending: Pending? = nil, draft: Draft? = nil) {
        self.entries = entries
        self.pending = pending
        self.draft = draft
    }

    /// One comment. A thread is its first entry plus its replies, which is why selection is a
    /// property of every entry of the thread rather than of the thread's first line alone.
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: String
        public let selection: SelectionState
        public let author: String
        /// The words without the suggestion fence, which `suggestion` carries instead.
        public let body: String
        public let suggestion: Suggestion?
        public let createdAt: Date
        /// Absent for an ordinary published comment: an indicator renders only when it has something
        /// to say.
        public let chip: Chip?
        /// Where the comment comes from and how much it matters, ahead of `chip`: what Claude Code's
        /// proposals carry and a person's comments do not.
        public let tags: [Chip]
        /// A reply renders indented under the comment it answers.
        public let isReply: Bool

        public init(
            id: String,
            selection: SelectionState,
            author: String,
            body: String,
            suggestion: Suggestion? = nil,
            createdAt: Date,
            chip: Chip? = nil,
            tags: [Chip] = [],
            isReply: Bool = false
        ) {
            self.id = id
            self.selection = selection
            self.author = author
            self.body = body
            self.suggestion = suggestion
            self.createdAt = createdAt
            self.chip = chip
            self.tags = tags
            self.isReply = isReply
        }
    }

    /// A comment's suggested change, drawn as a diff rather than as the fence it travels in.
    public struct Suggestion: Equatable, Sendable {
        /// Where the replaced rows start; `nil` where only the host knows, as for a person's
        /// suggestion, whose anchor is the last row of its range.
        public let line: Int?
        /// Empty where the replaced rows are not known — the list holds threads, not the file.
        public let original: [String]
        public let replacement: [String]

        public init(line: Int?, original: [String], replacement: [String]) {
            self.line = line
            self.original = original
            self.replacement = replacement
        }
    }

    /// What a thread has to admit about itself. Resolution outranks the rest: a settled thread is
    /// settled whether or not the host also no longer places it in the diff.
    public enum Chip: Equatable, Hashable, Sendable {
        /// Nothing in it is published — the reviewer's own, until the review is submitted.
        case draft
        case resolved
        case outdated
        /// Claude Code's comment for the author, waiting for the reviewer to accept or reject it.
        case proposal
        /// Claude Code's note for the reviewer, which never leaves the Mac.
        case hint
        case highPriority
        case lowPriority
    }

    /// A comment on its way to the host, or one it refused. The words as they were sent, so what the
    /// reviewer wrote is never off the screen between `⌘⏎` and the read that brings it back.
    public struct Pending: Equatable, Sendable {
        public let body: String
        public let suggestion: String?
        /// Still travelling, or on the host and waiting for the read that replaces this row.
        public let isSending: Bool
        /// The host's own words when it refused it, verbatim — and then it is not sending.
        public let failure: String?
        /// The file it was written on, and `nil` where that is the file this list is of: a refusal
        /// parked on another file's layer has to say which one it is about.
        public let otherPath: String?

        public init(
            body: String,
            suggestion: String?,
            isSending: Bool,
            failure: String? = nil,
            otherPath: String? = nil
        ) {
            self.body = body
            self.suggestion = suggestion
            self.isSending = isSending
            self.failure = failure
            self.otherPath = otherPath
        }
    }

    /// The composer. `serial` is the draft's own, so SwiftUI builds a fresh text view per draft
    /// rather than carrying one across (ADR-010).
    public struct Draft: Equatable, Sendable {
        public let kind: Kind
        public let body: String
        /// The lines under the prose, absent for a draft that is prose alone.
        public let suggestion: String?
        public let serial: Int
        /// The host's own words when it refused this draft, verbatim.
        public let failure: String?

        public enum Kind: Equatable, Sendable {
            case newThread
            case reply
            /// A remark about the file rather than a line in it, opened from a file row.
            case wholeFile
        }

        public init(kind: Kind, body: String, suggestion: String?, serial: Int, failure: String? = nil) {
            self.kind = kind
            self.body = body
            self.suggestion = suggestion
            self.serial = serial
            self.failure = failure
        }
    }
}

extension CommentsFeature.State {
    public var content: CommentContent {
        CommentContent(
            entries: orderedThreads.flatMap { thread in
                thread.comments.enumerated().map { index, comment in
                    let (body, suggestion) = Self.split(comment, anchor: thread.anchor)
                    return CommentContent.Entry(
                        id: comment.id,
                        selection: thread.id == selection ? .active : .unselected,
                        author: comment.author,
                        body: body,
                        suggestion: suggestion,
                        createdAt: comment.createdAt,
                        chip: Self.chip(of: thread, comment: comment),
                        tags: Self.tags(of: comment),
                        isReply: index > 0
                    )
                }
            },
            pending: pending.map { pending in
                CommentContent.Pending(
                    body: pending.annotation.text,
                    suggestion: pending.annotation.suggestion?.replacement.joined(separator: "\n"),
                    isSending: pending.failure == nil,
                    failure: pending.failure,
                    otherPath: pending.annotation.path == path ? nil : pending.annotation.path
                )
            },
            draft: draft.map { draft in
                CommentContent.Draft(
                    kind: {
                        switch draft.target {
                        case .reply: return .reply
                        case .wholeFile: return .wholeFile
                        case .newThread: return .newThread
                        }
                    }(),
                    body: draft.body,
                    suggestion: draft.suggestion?.buffer,
                    serial: draft.serial,
                    failure: failure
                )
            }
        )
    }

    /// Splits a trailing ```` ```suggestion ```` fence off the words. A fence anywhere else stays
    /// in the words as typed: it is not the shape GitHub applies as a change.
    private static func split(
        _ comment: ReviewThread.Comment,
        anchor: ReviewThread.Anchor
    ) -> (body: String, suggestion: CommentContent.Suggestion?) {
        let opening = "```suggestion\n"
        let closing = "```"
        let text = comment.body.replacingOccurrences(of: "\r\n", with: "\n")
        guard let start = text.range(of: opening, options: .backwards),
              text.hasSuffix(closing) || text.hasSuffix(closing + "\n")
        else { return (comment.body, nil) }
        var block = String(text[start.upperBound...])
        while block.hasSuffix("\n") { block.removeLast() }
        guard block.hasSuffix(closing) else { return (comment.body, nil) }
        block.removeLast(closing.count)
        if block.hasSuffix("\n") { block.removeLast() }
        let words = text[..<start.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        var line: Int?
        if comment.proposal != nil, case let .line(anchored, _) = anchor {
            line = anchored
        }
        let suggestion = CommentContent.Suggestion(
            line: line,
            original: comment.proposal?.original ?? [],
            // An empty fence deletes the rows rather than replacing them with one blank one.
            replacement: block.isEmpty ? [] : block.components(separatedBy: "\n")
        )
        return (words, suggestion)
    }

    /// Where a comment of Claude Code's comes from, then how much it matters; medium says nothing.
    private static func tags(of comment: ReviewThread.Comment) -> [CommentContent.Chip] {
        guard let proposal = comment.proposal else { return [] }
        var tags: [CommentContent.Chip] = [proposal.audience == .developer ? .proposal : .hint]
        switch proposal.priority {
        case .high: tags.append(.highPriority)
        case .low: tags.append(.lowPriority)
        case .medium: break
        }
        return tags
    }

    /// A comment's own state where it has one — an unpublished draft — else its thread's.
    private static func chip(of thread: ReviewThread, comment: ReviewThread.Comment) -> CommentContent.Chip? {
        if comment.isDraft { return .draft }
        if thread.isResolved { return .resolved }
        return thread.isOutdated ? .outdated : nil
    }
}
