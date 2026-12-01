import Models

/// One row of the file pane, resolved: `FileTree` decides what a row *is*, the state decides what
/// state it is *in*, and `FileTreeView` only lays it out.
public struct FileContent: Identifiable, Equatable, Sendable {
    /// The tree row's id; on a file row it is its path, which is what the pane scrolls to.
    public let id: String
    public let selection: SelectionState
    public let kind: Kind
    /// The guided tour's file-mode step, resolved for exactly the selected file row while its
    /// anchor is live; `nil` on every other row and every folder row.
    public let tourStep: TourStep?

    public init(id: String, selection: SelectionState, kind: Kind, tourStep: TourStep? = nil) {
        self.id = id
        self.selection = selection
        self.kind = kind
        self.tourStep = tourStep
    }

    public enum Kind: Equatable, Sendable {
        case folder(Folder)
        case file(File)
    }

    /// A collapsed folder chain shows `docs/api` (see `FileTree`).
    public struct Folder: Equatable, Sendable {
        public let name: String
        public let depth: Int

        public init(name: String, depth: Int) {
            self.name = name
            self.depth = depth
        }
    }

    public struct File: Equatable, Sendable {
        /// What a click sends as `fileSelected`.
        public let id: ChangedFile.ID
        public let name: String
        public let depth: Int
        /// The change itself rather than a letter and a source path teased out of it: the row reads
        /// both off it and the theme colours the letter from it, so there is one source of truth.
        public let change: FileChange
        /// One value rather than a viewed flag beside a partial one: the tree's in-progress state
        /// and the wait for the store (ADR-009) are states of the same thing, and no
        /// combination of them can contradict here (ADR-009).
        public let mark: MarkState
        /// How many comment threads are on this file — every one of them, including the ones the
        /// diff cannot draw a marker for, because the tree is where the reviewer finds out a file
        /// has comments at all.
        public let commentCount: Int
        /// One of them holds an unsent comment, which the marker says in its own colour.
        public let hasDraft: Bool
        /// Every one of them is resolved, which the marker says by reading as settled.
        public let commentsResolved: Bool

        /// Built from the file it stands for, so nothing can pair one file's name with another's
        /// status — the fixtures behind the reference images go through here too.
        public init(
            file: ChangedFile,
            depth: Int,
            mark: MarkState,
            commentCount: Int = 0,
            hasDraft: Bool = false,
            commentsResolved: Bool = false
        ) {
            self.init(
                id: file.id,
                name: file.name,
                depth: depth,
                change: file.change,
                mark: mark,
                commentCount: commentCount,
                hasDraft: hasDraft,
                commentsResolved: commentsResolved
            )
        }

        public init(
            id: ChangedFile.ID,
            name: String,
            depth: Int,
            change: FileChange,
            mark: MarkState,
            commentCount: Int = 0,
            hasDraft: Bool = false,
            commentsResolved: Bool = false
        ) {
            self.id = id
            self.name = name
            self.depth = depth
            self.change = change
            self.mark = mark
            self.commentCount = commentCount
            self.hasDraft = hasDraft
            self.commentsResolved = commentsResolved
        }
    }
}
