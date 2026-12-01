import ComposableArchitecture
import Foundation
import Models

/// The diff pane: the highlighted atom, its folds, the split presentation, and the two children
/// that render *inside* a hunk's rows — the editor and the line layer. `files`, `selectedFileID`
/// and `marksInFlight` are the parent's to write; this feature only reads them.
@Reducer
public struct DiffFeature {
    /// One stop of the review inside a file: a hunk, or one run of a split hunk (ADR-009).
    /// Positional like the ids it holds and as perishable across a re-read — the durable
    /// identity is the line anchor, exactly as for hunks (ADR-003).
    public struct HunkLocation: Equatable, Hashable, Sendable {
        public let hunk: DiffHunk.ID
        /// `nil` addresses the whole hunk — the un-split presentation.
        public let run: Int?

        init(hunk: DiffHunk.ID, run: Int? = nil) {
            self.hunk = hunk
            self.run = run
        }
    }

    /// Where a session split lives: a file, and a line inside the hunk that was split.
    struct SplitAnchor: Equatable, Hashable, Sendable {
        let path: String
        let line: Int
    }

    @ObservableState
    public struct State: Equatable {
        public private(set) var files: [ChangedFile] = []
        public private(set) var selectedFileID: ChangedFile.ID?
        /// The comments on the whole review, pushed in by the parent beside `files`.
        /// The pane keeps them all rather than this file's alone: the markers are resolved per render
        /// from the selected file, and a selection change must not need a second write.
        public private(set) var threads: [ReviewThread] = []
        @Shared var marksInFlight: Set<String>

        /// One atom of the selected file — a hunk, or one run of a split hunk — none when it has
        /// none. Kept whether or not the diff has focus, so leaving the pane does not lose the
        /// reviewer's place (ADR-003, ADR-009).
        public private(set) var highlightedLocation: HunkLocation?
        /// Per-atom fold overrides for the selected file, independent of the viewed mark: `Enter`
        /// folds an unmarked hunk — or sub-hunk — without marking it and un-folds a marked one
        /// without clearing its mark.
        private var manualFolds: [HunkLocation: Bool] = [:]
        /// The stickiness record (ADR-009): every run mark enrolls its hunk's runs
        /// here as anchors, so a redelivery or a context change re-finds every piece.
        private var sessionSplits: Set<SplitAnchor> = []
        /// The one viewed file the reviewer re-opened with `descend` to read its lines again.
        private var manuallyExpandedFileID: ChangedFile.ID?
        /// Where the highlight was when a re-read at another context was asked for, as a line
        /// rather than as a hunk id (ADR-003). Cleared by the answer it belongs to.
        private var highlightAnchor: Int?
        /// The row `d`/`u` last aimed at, until a motion takes the reveal back (ADR-008). Named
        /// as a row rather than as an offset: the pane's offset is the view's own, but the row at
        /// its top edge is reported up (ADR-003), and that is enough to count from.
        private(set) var scrollTarget: String?
        /// The row id at the top of the pane's viewport, reported by the view (ADR-003's one
        /// row-shaped exception to ADR-008). Seeds where `l`/`i`/`t` enter a hunk.
        var topVisibleRowID: String?
        /// Not state, despite living here: a memo for the lex and the intra-line comparison
        /// `hunkContents` would otherwise repeat on every read.
        @ObservationStateIgnored var hunkRuns = HunkRunCache()
        /// Mirrors `ReviewFeature.State.focus == .diff`, written by the parent whenever focus
        /// changes.
        var isFocused = false
        /// Mirrors `ReviewFeature.State.tourAnchor`, narrowed to `.hunkMode` or `.lineMode` —
        /// `nil` whenever the tour's anchor is anything else.
        var tourStep: TourStep?

        public var editor: EditorFeature.State
        public var lineMode: LineModeFeature.State?
        /// The comment layer, absent until `c` opens it (issue #58). A place *in* a file, like the
        /// line layer: any selection gesture leaves it.
        public internal(set) var comments: CommentsFeature.State?

        public init(
            files: [ChangedFile] = [],
            selectedFileID: ChangedFile.ID? = nil,
            marksInFlight: Shared<Set<String>>,
            review: ReviewRef
        ) {
            self.files = files
            self.selectedFileID = selectedFileID
            _marksInFlight = marksInFlight
            editor = EditorFeature.State(
                files: files,
                selectedFileID: selectedFileID,
                review: review
            )
        }

        /// The parent's write, passed on to the two children that render inside a hunk's rows.
        /// `topVisibleRowID` survives it on purpose: a live re-read of the *same* file must not
        /// drop the reviewer's scroll position, and `entryLine` re-validates the name against the
        /// re-read hunk anyway, so a foreign id still cannot seed one (ADR-003).
        mutating func setFiles(_ files: [ChangedFile]) {
            self.files = files
            editor.setFiles(files)
            lineMode?.setFiles(files)
        }

        /// A different file's row ids mean nothing here, so this is the one write that still clears
        /// `topVisibleRowID` — the view's own memory of it is reset the same way, on `fileID`.
        mutating func setSelectedFileID(_ id: ChangedFile.ID?) {
            selectedFileID = id
            topVisibleRowID = nil
            editor.setSelectedFileID(id)
            lineMode?.setSelectedFileID(id)
        }

        /// The parent's write, passed on to an open layer — which closes when the file it was opened
        /// over has nothing left to show.
        mutating func setThreads(_ threads: [ReviewThread]) {
            self.threads = threads
            guard comments?.setThreads(threads) == false else { return }
            comments = nil
        }

        /// One authority for the key: `c` opens the layer over the selected file and closes it again.
        mutating func toggleComments() {
            guard comments == nil else {
                comments = nil
                return
            }
            openComments()
        }

        /// Opens the layer over the selected file, and does nothing where there is no file.
        /// `selecting` names the thread it lands on, for the refusal that re-opens it.
        ///
        /// A layer already up is *selected into* rather than rebuilt: a rebuild would throw away
        /// the comment in flight and the host's refusal, which are the only account of those words.
        mutating func openComments(selecting threadID: ReviewThread.ID? = nil) {
            guard let selectedFileID else { return }
            if comments != nil {
                comments?.select(threadID)
                return
            }
            comments = CommentsFeature.State(
                threads: threads.filter { $0.path == selectedFileID },
                path: selectedFileID,
                selecting: threadID
            )
        }

        /// This file's threads, which is what the markers and the counts are resolved from.
        var selectedFileThreads: [ReviewThread] {
            guard let selectedFileID else { return [] }
            return threads.filter { $0.path == selectedFileID }
        }

        public var selectedFile: ChangedFile? {
            guard let selectedFileID else { return nil }
            return files.first { $0.id == selectedFileID }
        }

        /// A binary file and an editless rename have none, which is what makes the
        /// highlight optional.
        var selectedHunks: [DiffHunk] { selectedFile?.hunks ?? [] }

        /// Where the editor puts its caret: the line-mode cursor, else the highlighted run's first
        /// change. New-side numbering, since that is the file Xcode opens (ADR-003).
        var editorLine: Int? {
            guard let location = highlightedLocation,
                  let hunk = selectedHunks.first(where: { $0.id == location.hunk })
            else { return nil }
            guard let cursor = lineMode?.cursor, let line = newSideLine(cursor, in: hunk)
            else { return hunk.anchorLine(ofRun: location.run) }
            return line
        }

        /// A pull request's composer seeds at the same visible-row entry `l`/`i`/`t` use over a
        /// working tree (ADR-003) — `editorLine`'s own rule otherwise, so `o`'s resolution is
        /// untouched.
        func composerEntryLine(for hunkID: DiffHunk.ID) -> Int? {
            guard lineMode == nil,
                  let hunk = selectedHunks.first(where: { $0.id == hunkID }),
                  let cursor = hunkEntryLine(for: hunkID),
                  let line = newSideLine(cursor, in: hunk)
            else { return editorLine }
            return line
        }

        /// The conversion `editorLine` and `composerEntryLine` both end with: a line inside `hunk`,
        /// as the new-side number it sits on. `nil` when `cursor` does not name a line in `hunk`.
        private func newSideLine(_ cursor: DiffLine.ID, in hunk: DiffHunk) -> Int? {
            guard let line = hunk.lines.firstIndex(where: { $0.id == cursor }) else { return nil }
            return hunk.lines[line].newNumber ?? hunk.newSideLine(before: line)
        }

        public var highlightedHunkID: DiffHunk.ID? { highlightedLocation?.hunk }

        mutating func highlight(_ id: DiffHunk.ID?) {
            highlight(id.map { HunkLocation(hunk: $0) })
        }

        mutating func highlight(_ location: HunkLocation?) {
            highlightedLocation = location
            // A motion takes the reveal back from `d`/`u`: the reviewer's place in the review is
            // the highlight, and that is what the pane has to show again (ADR-008).
            scrollTarget = nil
            clampHighlight()
        }

        /// For the case selection does not cover: a live update rewrote the selected file — or
        /// changed a hunk's granularity under the highlight. Staying inside the same hunk beats
        /// jumping (ADR-003's spirit). Called by the parent after every write to `files`.
        mutating func reclamp() {
            clampHighlight()
        }

        private mutating func clampHighlight() {
            let order = atomOrder
            guard let location = highlightedLocation else {
                highlightedLocation = order.first
                return
            }
            if order.contains(location) { return }
            let siblings = order.filter { $0.hunk == location.hunk }
            guard !siblings.isEmpty else {
                highlightedLocation = order.first
                return
            }
            if let run = location.run {
                highlightedLocation = siblings.last { ($0.run ?? 0) <= run } ?? siblings.first
            } else {
                highlightedLocation = siblings.first
            }
        }

        /// The hunk `line` falls in, or the nearest one after it. A wider context merges
        /// the reviewer's hunk into its neighbour and a narrower one can drop the line out
        /// of every hunk, so both have to land somewhere sensible (ADR-003).
        private static func hunk(around line: Int, in hunks: [DiffHunk]) -> DiffHunk? {
            hunks.first { line < $0.newStart + max($0.newCount, 1) } ?? hunks.last
        }

        /// The same resolution one level down: the atom `line` falls in, run-sized where the
        /// hunk it lands in renders split (ADR-003, ADR-009).
        private func location(around line: Int) -> HunkLocation? {
            guard let file = selectedFile,
                  let hunk = Self.hunk(around: line, in: file.hunks) else { return nil }
            guard isSplit(hunk, in: file) else { return HunkLocation(hunk: hunk.id) }
            let runs = hunk.changeRuns
            let run = runs.firstIndex { run in
                line < run.newStart + max(run.newCount, 1) + (run.newCount == 0 ? 1 : 0)
            } ?? runs.count - 1
            return HunkLocation(hunk: hunk.id, run: run)
        }

        /// Lands the highlight on the atom `line` falls in — the anchor's own resolution
        /// (ADR-003) — called by the parent when a re-read carries one over.
        mutating func highlight(atLine line: Int) {
            highlight(location(around: line))
        }

        /// Lands the highlight after a selection change: the first atom, or the last one when the
        /// reviewer rolled in from below (ADR-003).
        mutating func land(on landing: ReviewFeature.Landing) {
            let order = atomOrder
            highlightedLocation = landing == .firstHunk ? order.first : order.last
        }

        /// The clearing that belongs to leaving the selected file: looking is
        /// not a change of mind, so this is transient view state, not the mark.
        mutating func selectionWillChange() {
            manuallyExpandedFileID = nil
            manualFolds = [:]
        }

        /// Whether a hunk renders as its runs: split by key this session, or the index already
        /// holds a seam — its runs disagree (ADR-009).
        func isSplit(_ hunk: DiffHunk, in file: ChangedFile) -> Bool {
            guard !hunk.hasIndexResidue else { return false }
            let viewedRuns = hunk.viewedRuns
            guard viewedRuns.count > 1 else { return false }
            if viewedRuns.contains(true), viewedRuns.contains(false) {
                return true
            }
            let span = hunk.newStart ..< hunk.newStart + max(hunk.newCount, 1)
            return sessionSplits.contains { $0.path == file.path && span.contains($0.line) }
        }

        /// What hunk motion steps through and the diff pane renders: one stop per hunk, finer
        /// where a hunk is split (ADR-003, ADR-009).
        var atomOrder: [HunkLocation] {
            guard let file = selectedFile else { return [] }
            return file.hunks.flatMap { hunk -> [HunkLocation] in
                isSplit(hunk, in: file)
                    ? hunk.changeRuns.indices.map { HunkLocation(hunk: hunk.id, run: $0) }
                    : [HunkLocation(hunk: hunk.id)]
            }
        }

        /// Which atoms the diff pane folds to their banner (ADR-009).
        var collapsedAtoms: Set<HunkLocation> {
            guard let file = selectedFile else { return [] }
            let lookAgain = selectedFileID == manuallyExpandedFileID
            var atoms: Set<HunkLocation> = []
            for location in atomOrder {
                guard let hunk = file.hunks.first(where: { $0.id == location.hunk }) else { continue }
                let viewed = location.run.map { hunk.isRunViewed($0) } ?? hunk.isViewed
                if manualFolds[location] ?? (lookAgain ? false : viewed) {
                    atoms.insert(location)
                }
            }
            return atoms
        }

        /// How many of the selected file's atoms are folded away — resolved here so the pane can
        /// give the fold its curve without deriving one. Deliberately not the row count:
        /// that also moves on a file change, a context step and a re-read, none of which is a fold.
        public var collapsedAtomCount: Int { collapsedAtoms.count }

        /// The whole-hunk folds among `collapsedAtoms` — a split hunk folds per sub-hunk and
        /// deliberately never appears here.
        public var collapsedHunkIDs: Set<DiffHunk.ID> {
            Set(collapsedAtoms.compactMap { $0.run == nil ? $0.hunk : nil })
        }

        /// Derived rather than stored, so unmarking a hunk opens the file again by itself.
        public var isSelectedFileCollapsed: Bool {
            guard let file = selectedFile, !file.hunks.isEmpty else { return false }
            return file.isViewed && file.id != manuallyExpandedFileID
        }

        /// One layer inwards: out of a file that collapsed itself and into its content.
        mutating func expandSelectedFile() {
            manualFolds = [:]
            manuallyExpandedFileID = selectedFileID
        }

        /// Fold or un-fold the highlighted atom, leaving its mark untouched.
        mutating func toggleHighlightedFold() {
            guard let location = highlightedLocation else { return }
            manualFolds[location] = !collapsedAtoms.contains(location)
        }

        /// One layer inwards from the diff: the highlighted hunk opens as lines under a cursor.
        /// Silent no-ops, the pattern the motions set: a hunkless file has nothing to open, and a
        /// hunk with no change lines neither.
        mutating func enterLineLayer() {
            guard let location = highlightedLocation,
                  let hunk = selectedHunks.first(where: { $0.id == location.hunk }),
                  // Nothing on disk for a cursor to stand on, and nothing a line's own `Space`
                  // could stage (ADR-007).
                  !hunk.isIndexResidue else { return }
            let changeIDs = hunk.changeLineIDs
            guard let first = changeIDs.first else { return }
            let cursor = entryLine(in: hunk, run: location.run) ?? first
            lineMode = LineModeFeature.State(
                files: files,
                selectedFileID: selectedFileID,
                hunkID: hunk.id,
                cursor: cursor
            )
        }

        /// The same seed `enterLineLayer` uses, exposed for `ReviewFeature.insertRequested`'s
        /// hunk-mode anchor (ADR-003). `nil` when the hunk is unknown or nothing was reported and
        /// it renders as one atom — the caller's own fallback applies then, exactly as before this
        /// existed; a highlighted run always answers with at least its own first change.
        func hunkEntryLine(for hunkID: DiffHunk.ID) -> DiffLine.ID? {
            guard let hunk = selectedHunks.first(where: { $0.id == hunkID }) else { return nil }
            let run = highlightedLocation?.hunk == hunkID ? highlightedLocation?.run : nil
            return entryLine(in: hunk, run: run)
        }

        /// The first change line at or after the row that was visible when the reviewer entered,
        /// clamped to the highlighted atom — the whole hunk, or one run of a split one (ADR-003,
        /// ADR-009): a row outside `run`'s own span cannot seed a cursor on a different sub-hunk
        /// than the one under the highlight. Falls back to that run's own first change when `run`
        /// is given and nothing inside it matched; an un-split hunk (`run == nil`) instead returns
        /// `nil` for the caller's own fallback, unchanged from before this existed.
        private func entryLine(in hunk: DiffHunk, run: Int?) -> DiffLine.ID? {
            guard let run, hunk.changeRuns.indices.contains(run) else {
                return entryLineInWholeHunk(hunk)
            }
            let atom = hunk.changeRuns[run]
            let changeIDs = hunk.changeLineIDs(in: atom)
            guard !changeIDs.isEmpty else { return nil }
            guard let topVisibleRowID, let file = selectedFileID else { return changeIDs.first }
            let openingID = HunkContent.id(filename: file, hunkID: hunk.id, run: run)
            if topVisibleRowID == openingID { return changeIDs.first }
            for index in atom.lineIndices {
                let line = hunk.lines[index]
                guard topVisibleRowID == HunkContent.Line.id(filename: file, hunkID: hunk.id, line: line.id) else { continue }
                return changeIDs.first { $0 >= line.id } ?? changeIDs.last
            }
            return changeIDs.first
        }

        /// `entryLine`'s un-split case: the row may be anywhere in the hunk, and a miss is `nil`
        /// rather than a fallback — there is no narrower atom here for one to be "the first of".
        private func entryLineInWholeHunk(_ hunk: DiffHunk) -> DiffLine.ID? {
            guard let topVisibleRowID, let file = selectedFileID else { return nil }
            let changeIDs = hunk.changeLineIDs
            guard !changeIDs.isEmpty else { return nil }
            if topVisibleRowID == HunkContent.id(filename: file, hunkID: hunk.id, run: nil) { return changeIDs.first }
            for line in hunk.lines
                where topVisibleRowID == HunkContent.Line.id(filename: file, hunkID: hunk.id, line: line.id) {
                return changeIDs.first { $0 >= line.id } ?? changeIDs.last
            }
            return nil
        }

        /// How far `d`/`u` travels. Rows rather than a fraction of the window: a folded part is
        /// one row, so the step walks over what is already judged instead of through it.
        private static let scrollStep = 20

        /// Records the scroll the reviewer asked for. It moves nothing here — the highlight is
        /// their place in the *review* and stays put (ADR-008).
        ///
        /// Counted from the last target while one stands, not from the reported top row: that
        /// report is a round trip through the view, so a burst of presses would all count from the
        /// same stale row and spend one step between them.
        mutating func requestScroll(_ direction: DiffScroll.Direction) {
            let rows = hunkContents.rowIDs
            guard !rows.isEmpty else { return }
            let from = (scrollTarget ?? topVisibleRowID).flatMap { rows.firstIndex(of: $0) } ?? 0
            let step = direction == .down ? Self.scrollStep : -Self.scrollStep
            scrollTarget = rows[min(max(from + step, 0), rows.count - 1)]
        }

        /// Steps the global context, remembering the highlighted hunk by line so the re-read at
        /// the new size can find it again (ADR-003).
        mutating func anchorHighlightToCurrentHunk() {
            highlightAnchor = highlightedLocation.flatMap { location in
                selectedHunks.first { $0.id == location.hunk }?.anchorLine(ofRun: location.run)
            }
        }

        /// The write's own anchor, handed over by the editor once its answer lands (ADR-003).
        mutating func anchorHighlight(atLine line: Int) {
            highlightAnchor = line
        }

        /// Consumed by the parent's `apply`: the anchor belongs to the read that follows it.
        mutating func takeHighlightAnchor() -> Int? {
            defer { highlightAnchor = nil }
            return highlightAnchor
        }

        /// The layer's session survives an update that kept its hunk (ADR-009); nil'd by the parent
        /// when it does not, since a child cannot remove itself.
        mutating func revalidateLineMode() {
            guard lineMode != nil, lineMode?.revalidate() == false else { return }
            lineMode = nil
        }

        /// The hunks of the selected file the index already holds (ADR-009).
        public var viewedHunkIDs: Set<DiffHunk.ID> {
            Set(selectedHunks.lazy.filter(\.isViewed).map(\.id))
        }
    }

    public enum Action {
        case nextAtomRequested
        case previousAtomRequested
        case descendRequested
        case foldToggled
        case scrollRequested(DiffScroll.Direction)
        /// The row now at the pane's top edge, reported as the reviewer scrolls (ADR-003).
        case topRowChanged(String?)
        case markFoldApplied(HunkLocation, viewed: Bool)
        case markFoldReverted(HunkLocation)
        /// `c`, resolved to a semantic by the parent — no child takes a `KeyInput`.
        case commentsRequested
        /// A commented line's chip, which names the thread it is about. The keyboard has no
        /// equivalent: `j`/`k` step to a thread, they do not address one.
        case commentsOpened(selecting: ReviewThread.ID?)
        case lineMode(LineModeFeature.Action)
        case comments(CommentsFeature.Action)
        case editor(EditorFeature.Action)
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            /// Motion ran off the end of the file: the parent resolves the neighbour and lands the
            /// highlight (ADR-003).
            case rollOverRequested(offset: Int)
            /// `descend` opened the line layer: the parent moves `focus` to `.lines`.
            case enteredLineMode
        }
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        Scope(state: \.editor, action: \.editor) {
            EditorFeature()
        }
        Reduce { state, action in
            switch action {
            case .nextAtomRequested:
                return moveHighlight(by: 1, in: &state)

            case .previousAtomRequested:
                return moveHighlight(by: -1, in: &state)

            case .descendRequested:
                if state.isSelectedFileCollapsed {
                    state.expandSelectedFile()
                    return .none
                }
                state.enterLineLayer()
                guard state.lineMode != nil else { return .none }
                return .send(.delegate(.enteredLineMode))

            case .foldToggled:
                state.toggleHighlightedFold()
                return .none

            case let .scrollRequested(direction):
                state.requestScroll(direction)
                return .none

            case let .topRowChanged(rowID):
                state.topVisibleRowID = rowID
                return .none

            case let .markFoldApplied(location, viewed):
                state.manualFolds(setting: location, to: viewed)
                return .none

            case let .markFoldReverted(location):
                state.manualFolds(clearing: location)
                return .none

            case .commentsRequested:
                state.toggleComments()
                return .none

            case let .commentsOpened(threadID):
                // The mouse's way in, and it only ever opens: a chip that closed the layer would
                // make the second click on a thread undo the first. Silent over an open draft,
                // where `c` is silent too — the words would go with the layer (ADR-010).
                guard state.comments?.hasDraft != true else { return .none }
                state.openComments(selecting: threadID)
                return .none

            case .lineMode, .comments, .editor:
                return .none

            case .delegate:
                return .none
            }
        }
        .ifLet(\.lineMode, action: \.lineMode) {
            LineModeFeature()
        }
        .ifLet(\.comments, action: \.comments) {
            CommentsFeature()
        }
    }

    /// One step through the review: the next atom of this file, or — where there is none — a
    /// delegate for the parent to resolve the neighbouring file (ADR-003, ADR-009).
    private func moveHighlight(by offset: Int, in state: inout DiffFeature.State) -> Effect<Action> {
        let order = state.atomOrder
        guard let location = state.highlightedLocation,
              let index = order.firstIndex(of: location),
              order.indices.contains(index + offset)
        else {
            return .send(.delegate(.rollOverRequested(offset: offset)))
        }
        state.highlight(order[index + offset])
        return .none
    }

    /// Which fold a mark moves, or `nil` for one that folds nothing: a whole file, or a line
    /// selection, which is finer than the atom a fold covers.
    static func foldLocation(of target: MarkTarget) -> HunkLocation? {
        switch target {
        case let .hunk(_, hunk): HunkLocation(hunk: hunk.id)
        case let .run(_, hunk, run): HunkLocation(hunk: hunk.id, run: run)
        case .lines, .file: nil
        }
    }
}

extension DiffFeature.State {
    /// The optimistic fold `MarkingFeature` asks for on the press, before the seam answers.
    mutating func manualFolds(setting location: DiffFeature.HunkLocation, to viewed: Bool) {
        manualFolds[location] = viewed
        // A fold re-aims the pane at the row that stays, so it takes the reveal back from `d`/`u`
        // exactly as a motion does.
        scrollTarget = nil
    }

    mutating func manualFolds(clearing location: DiffFeature.HunkLocation) {
        manualFolds[location] = nil
    }

    /// The mark landed: the diff's half of `ReviewFeature.State.applyMark`, called synchronously
    /// just before it writes `files`. `wasSplit` and `disagrees` are the parent's,
    /// resolved from the pre- and post-write file respectively.
    mutating func settle(_ target: MarkTarget, viewed: Bool, wasSplit: Bool, disagrees: Bool) {
        switch target {
        case let .hunk(_, hunk):
            // A mark reasserts the fold: dropping the manual override lets `Space` fold the
            // hunk it marks and un-fold the one it clears.
            manualFolds = manualFolds.filter { $0.key.hunk != hunk.id }

        case let .run(_, hunk, run):
            manualFolds[DiffFeature.HunkLocation(hunk: hunk.id, run: run)] = nil
            for anchored in hunk.changeRuns {
                sessionSplits.insert(DiffFeature.SplitAnchor(path: target.path, line: anchored.anchorLine))
            }

        case let .lines(_, hunk, _):
            manualFolds = manualFolds.filter { $0.key.hunk != hunk.id }
            if wasSplit || disagrees {
                for anchored in hunk.changeRuns {
                    sessionSplits.insert(DiffFeature.SplitAnchor(path: target.path, line: anchored.anchorLine))
                }
            }

        case .file:
            manualFolds = [:]
            if viewed, manuallyExpandedFileID == target.path {
                manuallyExpandedFileID = nil
            }
        }
    }
}
