import Models
import SourceLexing

/// One part of the selected file's diff, resolved: everything the pane draws of it, in the order it
/// draws it, and nothing a view body has to derive.
///
/// A part is a whole hunk, or one change run of a hunk the index holds only some of (ADR-009) —
/// the unit a mark and a fold act on.
public struct HunkContent: Identifiable, Equatable, Sendable {
    /// `a.txt-2`, or `a.txt-2-r1` for a later run. Stored rather than derived at the call site:
    /// `DiffReveal` builds the same string, and the pane scrolls to nothing if the two drift.
    public let id: String
    public let filename: String
    public let hunkID: DiffHunk.ID
    /// Which change run of a divided hunk this part shows; `nil` for a whole hunk (ADR-009).
    public let run: Int?
    /// git's own `@@ -12,5 +12,6 @@`, or the run's own for one part of a split hunk (ADR-009).
    public let lineRange: String
    /// What git appends after the closing `@@`, usually the enclosing declaration. `nil` where git
    /// found none.
    public let heading: String?
    /// This part's mark, the wait included (ADR-009).
    public let mark: MarkState
    /// Whether the pane shows this part folded to its header. `lines` is carried either way — what
    /// a fold looks like is the view's answer, not the content's.
    public let isFolded: Bool
    public let selection: SelectionState
    /// Staged content the working tree does not have, with nothing here for `Space` to act on — the
    /// view swaps the checkbox for a word to that effect instead of one that would lie about what
    /// it does (ADR-007).
    public let isIndexResidue: Bool
    /// Threads hanging in this part that none of its lines renders — the removed side, an outdated
    /// anchor, a thread on a line the fold took away (ADR-008).
    public let commentCount: Int
    /// One of them holds an unsent comment, which the marker says in its own colour.
    public let hasDraft: Bool
    /// Every one of them is resolved, which the marker says by reading as settled (`CommentTally`).
    public let commentsResolved: Bool
    /// Whether the comment popover points at this part's header rather than at one of its lines.
    public let isCommentAnchor: Bool
    public let lines: [Line]
    /// The guided tour's hunk-mode or line-mode step, resolved for exactly the highlighted atom
    /// while its anchor is live; `nil` on every other part.
    public let tourStep: TourStep?

    public init(
        filename: String,
        hunkID: DiffHunk.ID,
        run: Int? = nil,
        lineRange: String,
        heading: String? = nil,
        mark: MarkState,
        isFolded: Bool = false,
        selection: SelectionState = .unselected,
        isIndexResidue: Bool = false,
        commentCount: Int = 0,
        hasDraft: Bool = false,
        commentsResolved: Bool = false,
        isCommentAnchor: Bool = false,
        lines: [Line] = [],
        tourStep: TourStep? = nil
    ) {
        id = Self.id(filename: filename, hunkID: hunkID, run: run)
        self.filename = filename
        self.hunkID = hunkID
        self.run = run
        self.lineRange = lineRange
        self.heading = heading
        self.mark = mark
        self.isFolded = isFolded
        self.selection = selection
        self.isIndexResidue = isIndexResidue
        self.commentCount = commentCount
        self.hasDraft = hasDraft
        self.commentsResolved = commentsResolved
        self.isCommentAnchor = isCommentAnchor
        self.lines = lines
        self.tourStep = tourStep
    }

    /// Whether the popover hangs anywhere in this part, on its header or on one of its lines — the
    /// question the pane's own fallback anchor asks before mounting a card of its own (#157).
    public var carriesCommentAnchor: Bool {
        isCommentAnchor || lines.contains(where: \.isCommentAnchor)
    }

    /// Built here so the id the pane scrolls to cannot drift from the id its row carries.
    public static func id(filename: String, hunkID: DiffHunk.ID, run: Int?) -> String {
        run.map { "\(filename)-\(hunkID)-r\($0)" } ?? "\(filename)-\(hunkID)"
    }

    /// One line of the part, resolved down to the ranges a view lays out.
    public struct Line: Identifiable, Equatable, Sendable {
        /// `a.txt-2-l7`.
        public let id: String
        public let line: DiffLine
        /// Its part's judgment, or the index already holding this one line: a judged part's lines
        /// step back so the ones still to read are what the eye lands on (ADR-009).
        public let isViewed: Bool
        /// What the lexer made of `line.text`, in that text's own UTF-16 offsets — classifications
        /// only, because the resolution layer cannot reach the `Theme` and so cannot name a colour
        /// even by accident. Empty for every language but Swift.
        public let tokens: [TokenRun]
        /// Which stretches of `line.text` differ from the line this one replaces, in the same
        /// UTF-16 offsets. Empty on a context line, on a change with no counterpart, and
        /// on a line rewritten outright.
        public let emphasis: [Range<Int>]
        /// Only a thread the diff really renders is counted here — the removed side, an outdated
        /// anchor and a file-level thread are the part's and the tree's business (ADR-008).
        public let commentCount: Int
        public let hasDraft: Bool
        /// Every thread on the line is resolved.
        public let commentsResolved: Bool
        /// The first of them, which is the one the chip opens — the rest are a `j` away. Resolved
        /// here because a view may not work out which thread a row is about.
        public let commentThreadID: ReviewThread.ID?
        /// Where the line cursor stands, which is the one selection that is a line's own rather
        /// than its part's (ADR-009).
        public let selection: SelectionState
        /// Whether the comment popover points at this line.
        public let isCommentAnchor: Bool

        public init(
            filename: String,
            hunkID: DiffHunk.ID,
            line: DiffLine,
            isViewed: Bool,
            tokens: [TokenRun] = [],
            emphasis: [Range<Int>] = [],
            commentCount: Int = 0,
            hasDraft: Bool = false,
            commentsResolved: Bool = false,
            commentThreadID: ReviewThread.ID? = nil,
            selection: SelectionState = .unselected,
            isCommentAnchor: Bool = false
        ) {
            id = Self.id(filename: filename, hunkID: hunkID, line: line.id)
            self.line = line
            self.isViewed = isViewed
            self.tokens = tokens
            self.emphasis = emphasis
            self.commentCount = commentCount
            self.hasDraft = hasDraft
            self.commentsResolved = commentsResolved
            self.commentThreadID = commentThreadID
            self.selection = selection
            self.isCommentAnchor = isCommentAnchor
        }

        public static func id(filename: String, hunkID: DiffHunk.ID, line: DiffLine.ID) -> String {
            "\(filename)-\(hunkID)-l\(line)"
        }
    }
}

public extension [HunkContent] {
    /// Every row the pane draws, in order: each part's header, and the lines of the parts that are
    /// not folded. A folded part is one row, which is what makes `d` step over what is judged.
    var rowIDs: [String] {
        flatMap { [$0.id] + ($0.isFolded ? [] : $0.lines.map(\.id)) }
    }
}

/// The diff pane's dead ends, none of which is an error: which one it is, is the state's call; what
/// it says is the view's, because a user-facing string is a naming decision.
public enum DiffPlaceholder: Equatable, Sendable {
    case noFileSelected
    case noContentChanges
    case binaryFile
    /// The file changed and the host did not send the change's text. Its own case rather than
    /// `binaryFile`'s because the reviewer can do something about one of them and not the other.
    case diffUnavailable
}
