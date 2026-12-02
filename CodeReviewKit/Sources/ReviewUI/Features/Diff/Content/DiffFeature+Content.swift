import Models
import SourceLexing

/// What the diff pane renders, answered here rather than in a view body.
extension DiffFeature.State {
    /// The whole hunk's, for a hunk that renders as one atom (ADR-009).
    private func mark(of hunk: DiffHunk, in path: String) -> MarkState {
        if MarkTarget.isInFlight(marksInFlight, forHunk: hunk.id, of: path) { return .pending }
        if hunk.isViewed { return .viewed }
        return hunk.viewedLines.isEmpty && !hunk.hasIndexResidue ? .unviewed : .partiallyViewed
    }

    /// Every sub-hunk's, in one pass (ADR-009).
    private func runMarks(of hunk: DiffHunk, in path: String) -> [MarkState] {
        let staged = Set(hunk.viewedLines)
        let runs = hunk.changeRuns
        return hunk.viewedRuns.enumerated().map { run, isViewed in
            if MarkTarget.isInFlight(marksInFlight, forRun: run, ofHunk: hunk.id, of: path) { return .pending }
            if isViewed { return .viewed }
            guard !hunk.hasIndexResidue else { return .partiallyViewed }
            return staged.isDisjoint(with: hunk.changeLineIDs(in: runs[run])) ? .unviewed : .partiallyViewed
        }
    }

    /// `nil` when no hunk of the selected file still shows the captured slice, which is
    /// when the editor renders from the session alone (see `liveHunkID`).
    private var editedHunkID: DiffHunk.ID? {
        editor.session?.liveHunkID(in: selectedFile)
    }

    // swiftlint:disable:next todo
    // TODO: the earlier terminal host drew a session as an inline row instead; it needs its own
    // resolution when it lands, not a `Kind` case on every part.

    /// Every part of the selected file, in the order the pane draws them: a whole hunk, or one
    /// change run of a hunk the index holds only some of (ADR-009).
    ///
    /// One resolution, not two. The SwiftUI host draws an open session as a card over the pane and
    /// keeps every part's own lines underneath it (ADR-010), so no part is ever replaced by an
    /// editing surface — a session is the host's business, not the diff's.
    public var hunkContents: [HunkContent] {
        guard let key = contentKey else { return [] }
        return hunkRuns.contents(for: key) { resolveHunkContents() }
    }

    /// Everything `resolveHunkContents` reads, in one value. Built here and nowhere else: an input
    /// missing from it is a pane that does not redraw.
    private var contentKey: HunkRunCache.ContentKey? {
        guard let file = selectedFile else { return nil }
        return HunkRunCache.ContentKey(
            file: file,
            collapsed: collapsedAtoms,
            splitHunks: Set(file.hunks.filter { isSplit($0, in: file) }.map(\.id)),
            threads: selectedFileThreads,
            anchor: commentAnchorRow,
            lineMode: lineMode.map { .init(hunkID: $0.hunkID, cursor: $0.cursor) },
            editedHunk: editedHunkID,
            marksInFlight: marksInFlight,
            highlighted: highlightedLocation,
            isFocused: isFocused,
            tourStep: tourStep
        )
    }

    private func resolveHunkContents() -> [HunkContent] {
        guard let file = selectedFile else { return [] }
        let anchor = commentAnchorRow
        let collapsed = collapsedAtoms
        let language = SourceLanguage(path: file.path)
        let comments = CommentMarks(threads: selectedFileThreads, hunks: file.hunks)
        let resolution = Resolution(
            file: file,
            language: language,
            collapsed: collapsed,
            comments: comments,
            anchor: anchor
        )
        return file.hunks.flatMap { hunk -> [HunkContent] in
            if let lineMode, lineMode.hunkID == hunk.id {
                return [lineLayerPart(of: hunk, cursor: lineMode.cursor, in: resolution)]
            }
            // A session bypasses the run partition and shows its hunk's lines whatever the mark
            // says (ADR-010).
            guard hunk.id != editedHunkID else {
                return [wholePart(of: hunk, folded: false, in: resolution)]
            }
            guard isSplit(hunk, in: file) else {
                let folded = collapsed.contains(DiffFeature.HunkLocation(hunk: hunk.id))
                return [wholePart(of: hunk, folded: folded, in: resolution)]
            }
            return splitParts(of: hunk, in: resolution)
        }
    }

    /// What every part of one file resolves against, worked out once rather than per hunk.
    private struct Resolution {
        let file: ChangedFile
        let language: SourceLanguage
        let collapsed: Set<DiffFeature.HunkLocation>
        let comments: CommentMarks
        /// The row the comment popover points at, so each builder can flag its own (ADR-008).
        let anchor: String?
    }
    public var editorCard: EditorCardContent? {
        guard let session = editor.session else { return nil }
        let hunkID = session.liveHunkID(in: selectedFile)
        let hunk = hunkID.flatMap { id in selectedFile?.hunks.first { $0.id == id } }
        let (folders, name) = pathSegments(session.path)
        return EditorCardContent(
            serial: session.serial,
            folders: folders,
            name: name,
            hunkHeader: hunk?.header,
            buffer: session.buffer,
            initialCaretOffset: session.initialCaretOffset,
            anchorLine: session.anchorLine,
            tokens: hunkRuns.runs(inBuffer: session.buffer, language: SourceLanguage(path: session.path))
        )
    }

    /// Which row the popover points at: the line the selected thread — or the open draft — hangs on,
    /// else the banner of the hunk it is in, else the highlighted hunk's. A thread the diff does not
    /// render is never moved to a substitute *thread's* row; the banner is where the
    /// popover hangs instead, and the list is where the thread itself is read.
    var commentAnchorRow: String? {
        guard let comments, let file = selectedFileID else { return nil }
        if let line = comments.anchorLine,
           let hunk = selectedHunks.first(where: { hunk in hunk.lines.contains { $0.newNumber == line } }),
           let match = hunk.lines.first(where: { $0.newNumber == line }) {
            // A folded part draws no lines, so its header is what is left to hang the popover on.
            let isCollapsed = collapsedAtoms.contains { $0.hunk == hunk.id }
            return isCollapsed ? HunkContent.id(filename: file, hunkID: hunk.id, run: nil)
                : HunkContent.Line.id(filename: file, hunkID: hunk.id, line: match.id)
        }
        // Its *own* hunk's banner: a removed-side anchor and an outdated one still say which hunk
        // they are in, and the highlight may be nowhere near it.
        if let thread = comments.selectedThread,
           let hunk = CommentMarks.hunk(holding: thread, in: selectedHunks) {
            return HunkContent.id(filename: file, hunkID: hunk.id, run: nil)
        }
        return highlightedLocation.map { HunkContent.id(filename: file, hunkID: $0.hunk, run: $0.run) }
            ?? selectedHunks.first.map { HunkContent.id(filename: file, hunkID: $0.id, run: nil) }
    }

    /// A hunk that renders as one part (ADR-009): its header, then every line it holds.
    private func wholePart(of hunk: DiffHunk, folded: Bool, in resolution: Resolution) -> HunkContent {
        let (file, comments, anchor) = (resolution.file, resolution.comments, resolution.anchor)
        let location = DiffFeature.HunkLocation(hunk: hunk.id)
        let runs = hunkRuns.runs(of: hunk, in: file.path, language: resolution.language)
        let staged = Set(hunk.viewedLines)
        let banner = comments.tally(inHunk: hunk.id)
        let isViewed = hunk.isViewed
        return HunkContent(
            filename: file.path,
            hunkID: hunk.id,
            lineRange: hunk.header,
            heading: hunk.heading.isEmpty ? nil : hunk.heading,
            mark: mark(of: hunk, in: file.path),
            isFolded: folded,
            selection: selection(of: location),
            isIndexResidue: hunk.isIndexResidue,
            commentCount: banner.count,
            hasDraft: banner.hasDraft,
            commentsResolved: banner.isResolved,
            isCommentAnchor: anchor == HunkContent.id(filename: file.path, hunkID: hunk.id, run: nil),
            lines: hunk.lines.map {
                line(
                    $0,
                    of: hunk,
                    runs: runs,
                    staged: staged,
                    isViewed: isViewed,
                    cursor: nil,
                    selection: selection(of: location),
                    in: resolution
                )
            },
            tourStep: tourStep(of: location)
        )
    }

    /// A hunk the index holds only some of, one part per change run (ADR-009). A run owns every
    /// line up to the next run's own start, leading context included, so the parts partition the
    /// hunk rather than sharing any line.
    private func splitParts(of hunk: DiffHunk, in resolution: Resolution) -> [HunkContent] {
        let (file, comments, anchor) = (resolution.file, resolution.comments, resolution.anchor)
        let changeRuns = hunk.changeRuns
        let marks = runMarks(of: hunk, in: file.path)
        let viewed = hunk.viewedRuns
        let runs = hunkRuns.runs(of: hunk, in: file.path, language: resolution.language)
        let staged = Set(hunk.viewedLines)
        return changeRuns.indices.map { run in
            let location = DiffFeature.HunkLocation(hunk: hunk.id, run: run)
            let start = run == 0 ? 0 : changeRuns[run].lineIndices.lowerBound
            let end = run + 1 < changeRuns.count ? changeRuns[run + 1].lineIndices.lowerBound : hunk.lines.count
            // Only the first part carries the banner's count, so the hunk is counted once.
            let banner = run == 0 ? comments.tally(inHunk: hunk.id) : CommentTally()
            return HunkContent(
                filename: file.path,
                hunkID: hunk.id,
                run: run,
                lineRange: changeRuns[run].header,
                // Only the first part carries git's own heading; a later one names no declaration
                // git ever attributed to it.
                heading: run == 0 && !hunk.heading.isEmpty ? hunk.heading : nil,
                mark: marks[run],
                isFolded: resolution.collapsed.contains(location),
                selection: selection(of: location),
                isIndexResidue: hunk.isIndexResidue,
                commentCount: banner.count,
                hasDraft: banner.hasDraft,
                commentsResolved: banner.isResolved,
                isCommentAnchor: anchor == HunkContent.id(filename: file.path, hunkID: hunk.id, run: run),
                lines: hunk.lines[start..<end].map {
                    line(
                        $0,
                        of: hunk,
                        runs: runs,
                        staged: staged,
                        isViewed: viewed[run],
                        cursor: nil,
                        selection: selection(of: location),
                        in: resolution
                    )
                },
                tourStep: tourStep(of: location)
            )
        }
    }

    /// The hunk the line layer is open on: never folded, and the cursor's line is the only one
    /// carrying a selection of its own (ADR-009).
    private func lineLayerPart(of hunk: DiffHunk, cursor: DiffLine.ID, in resolution: Resolution) -> HunkContent {
        let (file, comments, anchor) = (resolution.file, resolution.comments, resolution.anchor)
        let runs = hunkRuns.runs(of: hunk, in: file.path, language: resolution.language)
        let staged = Set(hunk.viewedLines)
        let banner = comments.tally(inHunk: hunk.id)
        return HunkContent(
            filename: file.path,
            hunkID: hunk.id,
            lineRange: hunk.header,
            heading: hunk.heading.isEmpty ? nil : hunk.heading,
            mark: mark(of: hunk, in: file.path),
            selection: .unselected,
            isIndexResidue: hunk.isIndexResidue,
            commentCount: banner.count,
            hasDraft: banner.hasDraft,
            commentsResolved: banner.isResolved,
            isCommentAnchor: anchor == HunkContent.id(filename: file.path, hunkID: hunk.id, run: nil),
            lines: hunk.lines.map {
                line(
                    $0,
                    of: hunk,
                    runs: runs,
                    staged: staged,
                    isViewed: false,
                    cursor: cursor,
                    selection: .unselected,
                    in: resolution
                )
            }
        )
    }

    /// One line, resolved the same way whichever of the three builders asked for it.
    private func line(
        _ line: DiffLine,
        of hunk: DiffHunk,
        runs: HunkRunCache.Runs,
        staged: Set<DiffLine.ID>,
        isViewed: Bool,
        cursor: DiffLine.ID?,
        selection: SelectionState,
        in resolution: Resolution
    ) -> HunkContent.Line {
        let (path, comments) = (resolution.file.path, resolution.comments)
        let marker = comments.tally(onLine: line.newNumber)
        return HunkContent.Line(
            filename: path,
            hunkID: hunk.id,
            line: line,
            isViewed: isViewed || staged.contains(line.id),
            tokens: runs.tokens[line.id] ?? [],
            emphasis: runs.emphasis[line.id] ?? [],
            commentCount: marker.count,
            hasDraft: marker.hasDraft,
            commentsResolved: marker.isResolved,
            commentThreadID: comments.threadID(onLine: line.newNumber),
            selection: cursor.map { $0 == line.id ? .active : .unselected } ?? selection,
            isCommentAnchor: resolution.anchor
                == HunkContent.Line.id(filename: path, hunkID: hunk.id, line: line.id)
        )
    }

    /// `nil` while there are rows to render, or while the card is up: the card renders the session
    /// now, so this guard's job is only to keep a dead end from appearing behind it.
    public var diffPlaceholder: DiffPlaceholder? {
        guard editor.session == nil else { return nil }
        guard let file = selectedFile else { return .noFileSelected }
        switch file.diff {
        case .binary:
            return .binaryFile

        case .unavailable:
            return .diffUnavailable

        case let .text(hunks):
            return hunks.isEmpty ? .noContentChanges : nil
        }
    }

    /// What the diff brings into view when the highlight moves, and how far the pane may move to
    /// do it: the hunk's banner, the separator that opens the highlighted sub-hunk, or the line
    /// layer's cursor row (ADR-009).
    public var diffReveal: DiffReveal? {
        guard let file = selectedFileID else { return nil }
        // While the layer is up the popover is what the pane has to keep on screen: stepping the
        // selection re-aims here, so nothing has to ask for a reveal.
        if comments != nil, let row = commentAnchorRow {
            return DiffReveal(rowID: row, placement: .nearestEdge)
        }
        // The pane holds the *hunk* on screen now, because that is what the card comes out of and
        // returns to (ADR-010). A file-anchored or orphaned session has no hunk to aim at — the
        // backdrop hides the pane either way, so the reveal is left exactly where it stood.
        if let session = editor.session {
            guard let hunkID = session.liveHunkID(in: selectedFile) else { return nil }
            return DiffReveal(rowID: HunkContent.id(filename: file, hunkID: hunkID, run: nil), placement: .nearestEdge)
        }
        if let lineMode {
            return DiffReveal(
                rowID: HunkContent.Line.id(filename: file, hunkID: lineMode.hunkID, line: lineMode.cursor),
                placement: .nearestEdge
            )
        }
        // `d`/`u` names a row of its own until the next motion takes the reveal back (ADR-008).
        if let scrollTarget {
            return DiffReveal(rowID: scrollTarget, placement: .topEdge)
        }
        guard let location = highlightedLocation else { return nil }
        if let run = location.run, run > 0 {
            return DiffReveal(rowID: HunkContent.id(filename: file, hunkID: location.hunk, run: run), placement: .topEdge)
        }
        return DiffReveal(rowID: HunkContent.id(filename: file, hunkID: location.hunk, run: nil), placement: .topEdge)
    }

    private func selection(of location: DiffFeature.HunkLocation) -> SelectionState {
        guard location == highlightedLocation else { return .unselected }
        return isFocused ? .active : .inactive
    }

    /// `nil` everywhere but the highlighted atom — the row `hunkMode`/`lineMode` anchor on, per
    /// `ReviewFeature.State.tourAnchor`'s own narrowing, already mirrored into `tourStep`.
    private func tourStep(of location: DiffFeature.HunkLocation) -> TourStep? {
        guard location == highlightedLocation else { return nil }
        return tourStep
    }
}

/// One file's comment threads, indexed for one render: what each rendered line carries, and what
/// each hunk holds. Built once per pass rather than searched per row, the way the lex and the
/// intra-line comparison are memoized.
///
/// A thread is addressed by path and line number, which is the only durable addressing there is:
/// `DiffLine.id` is a position inside its hunk and `DiffHunk.id` a position inside its file, and
/// neither survives a re-read.
private struct CommentMarks {
    private var lines: [Int: (tally: CommentTally, first: ReviewThread.ID)] = [:]
    private var hunks: [DiffHunk.ID: CommentTally] = [:]

    /// Walked in the layer's own display order, so the thread a line's chip opens is the one `j`
    /// starts on there — the host's array order would hand a settled remark over a live one.
    init(threads: [ReviewThread], hunks: [DiffHunk]) {
        for thread in CommentsFeature.State.ordered(threads) {
            if let line = thread.markableLine {
                lines[line, default: (tally: CommentTally(), first: thread.id)].tally.add(thread)
            }
            // Counted on the banner whether or not it has a row of its own: the removed side, an
            // outdated anchor and a widened-away line all belong to the hunk they are in, and none
            // of them may borrow a rendered line.
            guard let hunk = Self.hunk(holding: thread, in: hunks) else { continue }
            self.hunks[hunk.id, default: CommentTally()].add(thread)
        }
    }

    func tally(onLine line: Int?) -> CommentTally {
        line.flatMap { lines[$0]?.tally } ?? CommentTally()
    }

    func threadID(onLine line: Int?) -> ReviewThread.ID? {
        line.flatMap { lines[$0]?.first }
    }

    func tally(inHunk hunk: DiffHunk.ID) -> CommentTally {
        hunks[hunk] ?? CommentTally()
    }

    /// Which hunk a thread hangs inside, measured on the side it names: a removed-side thread
    /// belongs to the hunk whose *old* span holds it, and a file-level thread to none.
    static func hunk(holding thread: ReviewThread, in hunks: [DiffHunk]) -> DiffHunk? {
        guard case let .line(line, side) = thread.anchor else { return nil }
        return hunks.first { hunk in
            let span: Range<Int> = switch side {
            case .new: hunk.newStart ..< hunk.newStart + max(hunk.newCount, 1)
            case .old: hunk.oldStart ..< hunk.oldStart + max(hunk.oldCount, 1)
            }
            return span.contains(line)
        }
    }
}
