import Models

/// A path split into its folders and its own name, outermost folder first — shared by every band
/// that renders one (ADR-002).
func pathSegments(_ path: String) -> (folders: [String], name: String) {
    let segments = path.split(separator: "/").map(String.init)
    return (segments.dropLast().map(\.self), segments.last ?? path)
}

/// The diff pane's title: the file being reviewed, resolved to what the jump bar renders
/// (ADR-003). The path arrives split, because breaking a string into segments is a derivation
/// and a view lays out what it is handed.
public struct FileHeaderContent: Equatable, Sendable {
    public let change: FileChange
    public let path: String
    /// The folders above the file, outermost first — empty for a file at the repository's root.
    public let folders: [String]
    /// The file's own name, which the bar sets apart from the folders leading to it.
    public let name: String
    /// The bar carries the focus emphasis, which is why it has to know (ADR-003).
    public let isFocused: Bool
    /// This path is on the pasteboard, and the bar is confirming it. Defaults to
    /// the resting state: a bar that has not been clicked shows nothing.
    public let isPathCopied: Bool
    /// How many threads hang on this file, and whether one of them is the reviewer's own unsent
    /// remark — the tree's row already says this, and the bar is where the diff says it.
    public let commentCount: Int
    public let hasDraft: Bool
    /// Every one of them is resolved.
    public let commentsResolved: Bool

    public init(
        file: ChangedFile,
        isFocused: Bool,
        isPathCopied: Bool = false,
        commentCount: Int = 0,
        hasDraft: Bool = false,
        commentsResolved: Bool = false
    ) {
        self.init(
            change: file.change,
            path: file.path,
            isFocused: isFocused,
            isPathCopied: isPathCopied,
            commentCount: commentCount,
            hasDraft: hasDraft,
            commentsResolved: commentsResolved
        )
    }

    public init(
        change: FileChange,
        path: String,
        isFocused: Bool,
        isPathCopied: Bool = false,
        commentCount: Int = 0,
        hasDraft: Bool = false,
        commentsResolved: Bool = false
    ) {
        self.change = change
        self.path = path
        (folders, name) = pathSegments(path)
        self.isFocused = isFocused
        self.isPathCopied = isPathCopied
        self.commentCount = commentCount
        self.hasDraft = hasDraft
        self.commentsResolved = commentsResolved
    }
}

/// The title band's `x/y`: how many files carry a judgment, out of how many there are.
public struct ReviewProgressContent: Equatable, Sendable {
    public let viewed: Int
    public let total: Int

    public init(viewed: Int, total: Int) {
        self.viewed = viewed
        self.total = total
    }
}

/// Which of the three context asks are still available, and which of them is on.
/// `DiffContext.stepped` is the model's own answer, asked once here so three buttons do not
/// compare `DiffContext` values themselves.
public struct DiffContextSteps: Equatable, Sendable {
    public let canNarrow: Bool
    public let canWiden: Bool
    public let canShowWholeFile: Bool
    /// The whole file is the one showing, which is what the third button draws as active.
    public let isShowingWholeFile: Bool

    public init(canNarrow: Bool, canWiden: Bool, canShowWholeFile: Bool, isShowingWholeFile: Bool) {
        self.canNarrow = canNarrow
        self.canWiden = canWiden
        self.canShowWholeFile = canShowWholeFile
        self.isShowingWholeFile = isShowingWholeFile
    }

    /// Every ask that would move the ladder; one that lands where it started is the disabled one.
    public init(context: DiffContext) {
        let isShowingWholeFile = context == .full
        self.init(
            // Off the ladder there is nothing to step, although the model still answers `.narrow`
            // from `.full`.
            canNarrow: !isShowingWholeFile && context.stepped(.narrow) != context,
            canWiden: context.stepped(.widen) != context,
            canShowWholeFile: context.stepped(.full) != context,
            isShowingWholeFile: isShowingWholeFile
        )
    }
}

/// A refused commit's report — the reason and the reviewer's text, so it survives whatever
/// raced them. Resolved here so the banner takes plain values, not edit state.
public struct EditFailureContent: Equatable, Sendable {
    public let detail: String
    public let rejectedBuffer: String?

    public init(detail: String, rejectedBuffer: String?) {
        self.detail = detail
        self.rejectedBuffer = rejectedBuffer
    }
}

/// A refused mark's report — the file it happened on and the reason. The path is carried rather
/// than left to the message: the reviewer may have stepped off the file before the refusal
/// arrived, and a banner that named none could belong to any of them (ADR-009).
public struct MarkFailureContent: Equatable, Sendable {
    public let path: String
    public let detail: String

    public init(path: String, detail: String) {
        self.path = path
        self.detail = detail
    }
}
