/// A remark the reviewer leaves about code, changing nothing the code says.
///
/// Where it lands is the seam's business and nothing else's: a pending review comment on a pull
/// request, and nowhere at all in a working tree, whose notes go into the file as ordinary content.
/// That swap is the whole reason a remark is a value here rather than a `FileEdit` the reducer
/// assembles — a comment on a pull request is not an edit to a file.
///
/// It is the **one** sink for authoring in a pull request: the prose, the optional
/// suggestion under it, and whether it opens a thread or answers one.
public struct Annotation: Equatable, Sendable {
    public let path: String
    public let target: Target
    public let text: String
    /// What the reviewer wants those lines to read instead. Optional because most remarks are
    /// prose, and separate from `text` because GitHub's own model is a comment that *carries* a
    /// suggestion rather than a second kind of comment.
    public let suggestion: Suggestion?

    public init(path: String, target: Target, text: String, suggestion: Suggestion? = nil) {
        self.path = path
        self.target = target
        self.text = text
        self.suggestion = suggestion
    }

    public enum Target: Equatable, Sendable {
        /// A new thread at a line — 1-based, on the new side, the only side a comment can be
        /// anchored to a *change* on.
        case newThread(line: Int)
        /// An answer to a thread that already exists, by ``ReviewThread/id``.
        case reply(threadID: String)
        /// The file rather than a line in it, which is the host's own `FILE` subject and what a
        /// remark opened from a file row is about. It carries no suggestion: there are
        /// no lines named to propose a replacement for.
        case wholeFile
    }

    /// The replacement, and the lines it stands in for. `original` is carried so the head-blob
    /// precondition ADR-010 established still has something to verify against: a suggestion
    /// whose lines have moved since it was typed is stale, not something to guess at.
    public struct Suggestion: Equatable, Sendable {
        /// 1-based new-side lines, half-open.
        public let lines: Range<Int>
        public let original: [String]
        public let replacement: [String]

        public init(lines: Range<Int>, original: [String], replacement: [String]) {
            self.lines = lines
            self.original = original
            self.replacement = replacement
        }

        /// Nothing was changed, so there is no suggestion to send — the reviewer opened the
        /// composer with `i` and typed prose only.
        public var isUntouched: Bool { replacement == original }
    }
}
