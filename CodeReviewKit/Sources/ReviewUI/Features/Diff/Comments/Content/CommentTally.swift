import Models

/// What one comment marker stands for — a line's, a hunk banner's, a file row's: how many threads
/// hang under it, split by whether they are still open, and whether any of them holds an unsent
/// comment.
///
/// A resolved thread is settled on the host, so it is not counted beside the open ones: a file with
/// one open remark and three resolved ones has one thing left to answer, and its marker says *1*.
/// Only where nothing is open does the marker count the resolved threads, and then it reads as
/// resolved, so the reviewer still finds them without mistaking them for work.
public struct CommentTally: Equatable, Sendable {
    public private(set) var open: Int
    public private(set) var resolved: Int
    public private(set) var hasDraft: Bool

    public init(open: Int = 0, resolved: Int = 0, hasDraft: Bool = false) {
        self.open = open
        self.resolved = resolved
        self.hasDraft = hasDraft
    }

    /// The number the marker shows: the open threads, or the resolved ones where nothing is open.
    public var count: Int { open > 0 ? open : resolved }

    /// Every thread under the marker is resolved, which is what its look says. An unsent reply
    /// under a resolved thread is work that has not left, so the draft's look wins over it.
    public var isResolved: Bool { open == 0 && resolved > 0 && !hasDraft }

    mutating func add(_ thread: ReviewThread) {
        if thread.isResolved {
            resolved += 1
        } else {
            open += 1
        }
        hasDraft = hasDraft || thread.hasDraftComment
    }
}
