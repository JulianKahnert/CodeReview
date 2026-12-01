import ComposableArchitecture
import Foundation
import Models

/// The tree pane's own state: derived from the shared diff, never the source of it.
/// `files`, `selectedFileID` and `marksInFlight` are the parent's to write; this feature only
/// reads them.
@Reducer
public struct FileTreeFeature {
    @ObservableState
    public struct State: Equatable {
        public private(set) var files: [ChangedFile] = []
        public private(set) var selectedFileID: ChangedFile.ID?
        /// What each file's comment marker says, worked out beside the tree and for the same
        /// reason: a row costs a lookup instead of a scan of every thread per layout pass.
        public private(set) var commentCounts: [ChangedFile.ID: CommentTally] = [:]
        @Shared var marksInFlight: Set<String>
        public private(set) var tree: FileTree = .empty
        public private(set) var rows: [FileTree.Row] = []
        /// Tree order, which is the order `j` and `k` walk — not the order `files` arrive in.
        public private(set) var fileOrder: [ChangedFile.ID] = []
        /// Which files completed themselves (see *Why files complete themselves*), worked out
        /// beside `tree` and `rows`: a row costs a set lookup, not a re-derivation per layout pass.
        public private(set) var viewedFileIDs: Set<ChangedFile.ID> = []
        /// Files partly in the index — the tree's in-progress state. A hunkless file
        /// is never here: its mark is the whole entry, so it is either viewed or not.
        public private(set) var partiallyViewedFileIDs: Set<ChangedFile.ID> = []
        /// Whether `f` has narrowed the list to the files not yet viewed (*Walk the changed files*).
        public private(set) var showsUnviewedOnly = false
        /// `/`'s narrowing, over `ChangedFile.path` (*Find a file by name*).
        public private(set) var searchQuery = ""
        /// Whether the search field is mounted and holds the keyboard — separate from
        /// `searchQuery` because `↩` closes the field and keeps the query.
        public private(set) var isSearching = false
        /// The file the last landed mark left viewed. It stays in the filtered list so a row cannot
        /// vanish out from under the press that ticked it; `f` drops it.
        public private(set) var lastMarkedFileID: ChangedFile.ID?
        /// Mirrors `ReviewFeature.State.focus == .fileList`, written by the parent whenever focus
        /// changes — a plain `Bool` rather than sharing the whole `Focus` enum, so this pane cannot
        /// read layers that are none of its business.
        var isFocused = false
        /// Mirrors `ReviewFeature.State.tourAnchor`, narrowed to `.fileMode` — `nil` whenever the
        /// tour's anchor is anything else, so this pane cannot read a step that is none of its
        /// business either.
        var tourStep: TourStep?

        public init(
            files: [ChangedFile] = [],
            selectedFileID: ChangedFile.ID? = nil,
            marksInFlight: Shared<Set<String>>
        ) {
            self.files = files
            self.selectedFileID = selectedFileID
            _marksInFlight = marksInFlight
        }

        /// The parent's write, paired with `rebuild()` below.
        mutating func setFiles(_ files: [ChangedFile]) {
            self.files = files
        }

        mutating func setSelectedFileID(_ id: ChangedFile.ID?) {
            selectedFileID = id
            // The cursor's file is never filtered away, so moving the cursor is what lets the file
            // it left drop out of the list.
            if showsUnviewedOnly || !searchQuery.isEmpty {
                rebuild()
            }
        }

        /// `f`. One authority for the flip, so a later route cannot come to mean something else.
        mutating func toggleFilter() {
            showsUnviewedOnly.toggle()
            lastMarkedFileID = nil
            rebuild()
        }

        /// `/`. Idempotent: pressed again while already searching, nothing moves — the query has
        /// not, so there is nothing to rebuild for.
        mutating func startSearch() {
            isSearching = true
        }

        /// What is typed into the field.
        mutating func setSearchQuery(_ query: String) {
            searchQuery = query
            rebuild()
        }

        /// `Esc` clears the query and closes the field; `↩` closes it and keeps the query.
        mutating func endSearch(clearing: Bool) {
            isSearching = false
            guard clearing else { return }
            searchQuery = ""
            rebuild()
        }

        /// The parent's write, from a mark that left the file viewed. No rebuild — its caller's
        /// `writeFiles` does one.
        mutating func noteMarkedViewed(_ id: ChangedFile.ID) {
            lastMarkedFileID = id
        }

        /// The parent's write. Counted here rather than in the row, so a fifty-file
        /// tree does not walk every thread fifty times.
        mutating func setThreads(_ threads: [ReviewThread]) {
            commentCounts = threads.reduce(into: [:]) { counts, thread in
                counts[thread.path, default: CommentTally()].add(thread)
            }
        }

        /// Carries the body of the old `didSet` on `files`: called by the parent, synchronously,
        /// on every write to the shared array.
        mutating func rebuild() {
            // The mark sets come from every changed file: the toolbar counts the change set, not
            // the rows the filter left on screen.
            viewedFileIDs = Set(files.lazy.filter(\.isViewed).map(\.id))
            partiallyViewedFileIDs = Set(files.lazy.filter(Self.isPartlyViewed).map(\.id))
            if lastMarkedFileID.map({ id in !files.contains { $0.id == id } }) == true {
                lastMarkedFileID = nil
            }
            // The filtered pane is never empty: a re-read that dropped the cursor's file can leave
            // every survivor filtered out, and the rebuild the landing triggers narrows it again.
            let listed = files.filter(isListed)
            // The fallback is `f`'s alone: a search that matched nothing must stay empty, or one
            // stray keystroke would flash the whole tree back and read as the search having failed.
            let shown = listed.isEmpty && searchQuery.isEmpty ? files : listed
            tree = FileTree(files: shown)
            rows = tree.rows
            fileOrder = rows.compactMap { $0.file?.id }
        }

        /// The cursor's file survives both narrowings, so the selection can never point at a row
        /// nobody can see. Otherwise the query and `f` are AND-ed: both narrow, neither replaces
        /// the other.
        private func isListed(_ file: ChangedFile) -> Bool {
            if file.id == selectedFileID { return true }
            return matchesQuery(file) && survivesUnviewedFilter(file)
        }

        private func matchesQuery(_ file: ChangedFile) -> Bool {
            searchQuery.isEmpty || file.path.localizedCaseInsensitiveContains(searchQuery)
        }

        /// The file the last mark completed is an exemption for **this** filter only — hoisting it
        /// beside `selectedFileID` would make it survive a search it does not match.
        private func survivesUnviewedFilter(_ file: ChangedFile) -> Bool {
            !showsUnviewedOnly || !file.isViewed || file.id == lastMarkedFileID
        }

        /// Some of the file has reached the index but not the whole entry. The mode bit is why
        /// this is not just "some hunks": content staged with a `chmod` declined reads
        /// all-hunks-viewed and in-progress, never complete, or the assembled commit would
        /// silently drop the `+x` (ADR-009).
        private static func isPartlyViewed(_ file: ChangedFile) -> Bool {
            // One staged line is progress (ADR-009): a file the reviewer has taken three
            // lines of reads in-progress, not untouched — the finest atom feeds the same
            // derivation the run and the hunk do. Residue counts as well: the index holds
            // content of this file either way, and it is what `Space` will flush.
            !file.isViewed && file.hunks.contains { !$0.viewedLines.isEmpty || $0.hasIndexResidue }
        }

        /// The `x` of the file band's `x/y` progress count; `y` is `files.count`.
        public var viewedFileCount: Int { viewedFileIDs.count }

        /// A query is up and nothing matches it — the cursor's own row does not count as a match.
        public var hasNoSearchMatches: Bool {
            !searchQuery.isEmpty && !files.contains(where: matchesQuery)
        }
    }

    public enum Action {
        /// The pane's own click. Selection itself is written by the parent, so a click resolves
        /// nothing here beyond naming which file.
        case fileSelected(ChangedFile.ID)
        /// What is typed into the search field.
        case searchQueryChanged(String)
        /// The field's own focus report — claimed by `/` or a click, lost to a click elsewhere.
        /// The keyboard routes (`/`, `Esc`, `↩`) go through `ReviewFeature`, which owns every key
        /// (ADR-008).
        case searchFocusChanged(Bool)
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            case selectionRequested(ChangedFile.ID?, landing: ReviewFeature.Landing)
        }
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .fileSelected(id):
                return .send(.delegate(.selectionRequested(id, landing: .firstHunk)))

            case let .searchQueryChanged(query):
                state.setSearchQuery(query)
                return .none

            case let .searchFocusChanged(isFocused):
                if isFocused {
                    state.startSearch()
                } else if state.isSearching {
                    // The echo of the reducer's own `Esc`/`↩`: `isSearching` is already `false` by
                    // the time the field's own resignation arrives, so this must be a no-op.
                    state.endSearch(clearing: false)
                }
                return .none

            case .delegate:
                return .none
            }
        }
    }

    /// The next file below the vanished one, or the one above when it was last —
    /// landing at the top of the tree would move the reviewer over a change they may
    /// not have made.
    static func neighbour(
        of id: ChangedFile.ID,
        in order: [ChangedFile.ID],
        surviving: (ChangedFile.ID) -> Bool
    ) -> ChangedFile.ID? {
        guard let index = order.firstIndex(of: id) else { return nil }
        return order[order.index(after: index)...].first(where: surviving)
            ?? order[..<index].last(where: surviving)
    }

    /// Stops at both ends of `order`. Nothing in this app wraps around: past the last hunk
    /// the review rolls into the next *file* (ADR-003), never back to the top of this one. Also
    /// used by `SubmitReviewFeature.moveVerdict`, over the verdict list — one copy for both.
    static func step<ID: Equatable>(from id: ID?, by offset: Int, in order: [ID]) -> ID? {
        guard let id, let index = order.firstIndex(of: id) else { return order.first }
        return order[(index + offset).clamped(to: 0...(order.count - 1))]
    }
}
