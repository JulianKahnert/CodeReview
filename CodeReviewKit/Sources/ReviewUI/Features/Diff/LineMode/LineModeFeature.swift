import ComposableArchitecture
import Foundation
import Models

/// The line layer under a hunk (ADR-009): a line cursor, and only the keys that mean something over
/// it. `.ifLet` under `DiffFeature`, since the editor and the line cursor both render *inside*
/// `hunkContents` and TCA siblings cannot read each other.
@Reducer
public struct LineModeFeature {
    @ObservableState
    public struct State: Equatable {
        private(set) var files: [ChangedFile]
        private(set) var selectedFileID: ChangedFile.ID?
        let hunkID: DiffHunk.ID
        /// `Space` acts on the cursor line directly (ADR-009).
        private(set) var cursor: DiffLine.ID

        public init(
            files: [ChangedFile] = [],
            selectedFileID: ChangedFile.ID? = nil,
            hunkID: DiffHunk.ID,
            cursor: DiffLine.ID
        ) {
            self.files = files
            self.selectedFileID = selectedFileID
            self.hunkID = hunkID
            self.cursor = cursor
        }

        /// `DiffFeature`'s copy of the parent's diff, passed on.
        mutating func setFiles(_ files: [ChangedFile]) {
            self.files = files
        }

        mutating func setSelectedFileID(_ id: ChangedFile.ID?) {
            selectedFileID = id
        }

        var hunk: DiffHunk? {
            guard let selectedFileID else { return nil }
            return files.first { $0.id == selectedFileID }?.hunks.first { $0.id == hunkID }
        }

        /// The cursor walks change lines only: every position is one `Space` can mean
        /// (ADR-009). Clamped at the hunk's ends — no wrap, like every motion.
        mutating func moveCursor(by offset: Int) {
            guard let hunk else { return }
            let ids = hunk.changeLineIDs
            guard let index = ids.firstIndex(of: cursor) else { return }
            cursor = ids[(index + offset).clamped(to: 0...(ids.count - 1))]
        }

        /// The layer's session survives an update that kept its hunk — the cursor clamped to a
        /// change line that still exists. `false` when the hunk itself is gone, which is what
        /// tells the parent to nil this state — a child cannot remove itself.
        @discardableResult
        mutating func revalidate() -> Bool {
            guard let hunk, let first = hunk.changeLineIDs.first else { return false }
            if !hunk.changeLineIDs.contains(cursor) {
                cursor = first
            }
            return true
        }
    }

    public enum Action {
        case nextLineRequested
        case previousLineRequested
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .nextLineRequested:
                state.moveCursor(by: 1)
                return .none

            case .previousLineRequested:
                state.moveCursor(by: -1)
                return .none
            }
        }
    }
}
