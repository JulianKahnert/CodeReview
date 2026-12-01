import SourceLexing

/// What the card over the review renders: the whole file, its path, and where it opens
/// (ADR-010). Resolved here rather than in a view body, the way every pane's content is —
/// `FileContent` and `HunkContent` among them.
public struct EditorCardContent: Equatable, Sendable {
    /// The session's own serial, carried as `.id(_:)` so SwiftUI builds a fresh text view per
    /// session (ADR-010).
    public let serial: Int
    public let folders: [String]
    public let name: String
    /// `nil` for a file-anchored session, which has no hunk to show a header for.
    public let hunkHeader: String?
    public let buffer: String
    public let initialCaretOffset: Int
    /// The file's own 1-based line the card scrolls to on appear.
    public let anchorLine: Int
    public let tokens: [TokenRun]

    public init(
        serial: Int,
        folders: [String],
        name: String,
        hunkHeader: String?,
        buffer: String,
        initialCaretOffset: Int,
        anchorLine: Int,
        tokens: [TokenRun] = []
    ) {
        self.serial = serial
        self.folders = folders
        self.name = name
        self.hunkHeader = hunkHeader
        self.buffer = buffer
        self.initialCaretOffset = initialCaretOffset
        self.anchorLine = anchorLine
        self.tokens = tokens
    }
}
