import Models
import SwiftUI

/// Renders the selected file's diff, with the highlighted hunk marked down its leading
/// edge. The file's path is not repeated here: it is the pane's title (see `Pane`).
struct DiffView: View {
    /// What the pane shows instead of rows.
    let placeholder: DiffPlaceholder?
    let rows: [HunkContent]
    /// What puts the file into `DiffMove`, so a step from one file's first hunk to the next
    /// file's is a change the pane reacts to, and what resets `lastReportedTopRow` below.
    let fileID: ChangedFile.ID?
    /// The row to bring into view and how far the pane may move to do it — resolved in the
    /// state, never worked out here (ADR-003).
    let reveal: DiffReveal?
    /// How many atoms of this file are folded away — what the fold's curve runs on, resolved in
    /// the state rather than counted here.
    let collapsedAtomCount: Int
    /// Driven from `ReviewView`, which owns every key the review binds (ADR-008).
    @Binding var scroll: DiffScroll
    /// The comments on this file, absent while the layer is closed. The popover hangs on the row the
    /// state marked as its anchor — and on the pane itself where that thread has no row at all: a
    /// thread the diff does not render is never moved to a substitute one.
    var comments: CommentContent?
    /// The composer's own round-trips, the shape the editor's take.
    var onCommentBodyChange: (String) -> Void = { _ in }
    var onCommentSuggestionChange: (String) -> Void = { _ in }
    /// A commented line's chip, naming the thread it hangs on: the mouse opens *that* remark,
    /// where `c` opens the file's list at its first.
    var onComments: (ReviewThread.ID?) -> Void = { _ in }
    /// The row now at the pane's top edge, reported as the reviewer scrolls — the one fact the
    /// pane hands up rather than down (ADR-008, ADR-003).
    var onTopRowChange: (String?) -> Void = { _ in }
    @Environment(\.theme) private var theme
    @Environment(\.animatesMotion) private var animatesMotion
    /// What was last reported, so a scroll tick that repeats the same top row does not resend it.
    @State private var lastReportedTopRow = TopRowMemo()
    /// What the pane measured of itself. Heights only: the stack sizes to its widest body on its
    /// own, and a banner is one viewport wide whatever that width turns out to be (ADR-003).
    @State private var headerHeights: [String: CGFloat] = [:]
    @State private var bodyHeights: [String: CGFloat] = [:]

    var body: some View {
        VStack(spacing: 0) {
            if let placeholder {
                Placeholder(text: placeholder.message)
            } else {
                rowList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.paneBackground)
        .overlay(alignment: .topLeading) {
            // Never alongside a row's own card: two composers claim the keyboard back from each
            // other until AppKit's "more Update Constraints in Window passes than there are views
            // in the window" guard fires (#157).
            if comments != nil, !rows.contains(where: \.carriesCommentAnchor) {
                popover
            }
        }
    }

    /// Built in one place, whichever of the two anchors it hangs on.
    @ViewBuilder
    private var popover: some View {
        if let comments {
            CommentPopover(
                content: comments,
                onBodyChange: onCommentBodyChange,
                onSuggestionChange: onCommentSuggestionChange
            )
        }
    }

    private var rowList: some View {
        // Not lazy, deliberately: a `LazyVStack` estimates the height of rows it has not laid out,
        // and every `y` this pane aims at is worked out from the heights it measured.
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { part in
                    banner(part)
                    lines(of: part)
                }
            }
            // Scoped to the fold's own value: on the row count it would cross-fade the pane on
            // every file change and animate every row of a long diff on every context step.
            .animation(animatesMotion ? Self.foldCurve : nil, value: collapsedAtomCount)
        }
        // Folded parts are shorter than the pane; unanchored, a two-axis scroll view centres them.
        .defaultScrollAnchor(.topLeading, for: .alignment)
        // A pinned banner unpins while the pane rubber-bands sideways, so there is no bounce where
        // the content fits. Wider content still bounces — SwiftUI has no knob for elasticity.
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollPosition($scroll.position)
        // `.bottom` only: a top margin moves the resting offset to -60 unconditionally, which
        // breaks `spendOwedHalfPages`'s `max(0, …)` clamp and this pane's own
        // `theLineCursorWalksBeforeThePaneMoves` test — both assume 0 is the top.
        .contentMargins(.bottom, scroll.margin, for: .scrollContent)
        .onScrollGeometryChange(for: DiffScroll.Metrics.self) {
            DiffScroll.Metrics(
                offset: $0.contentOffset.y,
                page: $0.containerSize.height,
                content: $0.contentSize.height
            )
        } action: { _, metrics in
            scroll.observe(metrics)
            report(topRow: layout.rowID(atContentY: metrics.offset))
        }
        // A different file's rows share no ids with the last one's, so the memory of what was
        // last reported has to reset the same way `topVisibleRowID` itself does (ADR-003).
        .onChange(of: fileID) { _, _ in lastReportedTopRow.id = nil }
        // The heights arrived, or a fold changed one: a held reveal is aimed again at where the
        // rows have settled, and the row at the top edge is whichever one stands there now.
        .onChange(of: layout) { _, new in
            scroll.layoutChanged(new)
            report(topRow: new.rowID(atContentY: scroll.metrics.offset))
        }
        // One notification for both moves, and the reveal applied first: a burst of presses reaches
        // the view as a single update, and half a page owed to it has to be counted from where the
        // reveal lands rather than from where the pane was standing when the burst began.
        .onChange(of: move, initial: true) { was, now in
            guard now.reveals(after: was), let reveal = now.reveal else { return }
            let glides = animatesMotion && now.glidesFrom(was)
            // Around the write, not inside `show`: the binding writes back after the mutating
            // call returns, so a transaction opened in there would already be closed.
            withAnimation(glides ? .default : nil) {
                scroll.show(reveal, in: layout, openingAnotherFile: now.file != was.file)
            }
        }
    }

    /// One part's banner, measured for `PaneLayout` — and the popover's anchor where the state hung
    /// it on the banner rather than on one of the lines.
    private func banner(_ part: HunkContent) -> some View {
        HunkHeaderRow(content: part)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeights[part.id] = $0 }
            .overlay(alignment: .bottomLeading) {
                if part.isCommentAnchor, comments != nil {
                    popover.pinnedToLeadingEdge()
                }
            }
    }

    /// One part's lines. The measurement sits *inside* the fold's frame on purpose: it has to read
    /// the body's natural height, and a folded body measured at zero would put every frame below
    /// it in the wrong place.
    private func lines(of part: HunkContent) -> some View {
        HunkBodyView(
            content: part,
            comments: comments,
            onComments: onComments,
            onCommentBodyChange: onCommentBodyChange,
            onCommentSuggestionChange: onCommentSuggestionChange
        )
        .equatable()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeights[part.id] = $0 }
        // The fold clips one view: the body keeps its natural size while its container animates to
        // zero, so the tints and the numbers stay under their lines for the whole curve.
        // Both heights are definite on purpose — a frame cannot travel to or from an unspecified
        // one, and the curve would be a cut.
        .frame(height: part.isFolded ? 0 : bodyHeights[part.id], alignment: .top)
        .animation(animatesMotion ? Self.foldCurve : nil, value: part.isFolded)
        .clipped()
        .allowsHitTesting(part.isFolded == false)
    }

    /// What a fold runs on, and the rows below it with it — the two have to be one curve or the
    /// banner that stays would part company with the lines that go. Shorter than `.default` and
    /// critically damped: judging a hunk is the key a reviewer presses most, so the fold has to be
    /// over before the next press rather than something to sit through, and a height that bounced
    /// would read as the lines coming back.
    private static let foldCurve = Animation.spring(response: 0.22, dampingFraction: 1)

    /// Where the rows sit, from what the pane measured — the one thing the view derives, and it
    /// derives a `y` from a row's name and a name back from an offset, nothing more (ADR-003).
    private var layout: PaneLayout {
        PaneLayout(rows: rows, headerHeights: headerHeights, bodyHeights: bodyHeights)
    }

    /// The one fact the pane hands up rather than down (ADR-008, ADR-003), and only when it
    /// changes: a scroll tick that lands on the same row does not resend it.
    private func report(topRow: String?) {
        guard topRow != lastReportedTopRow.id else { return }
        lastReportedTopRow.id = topRow
        onTopRowChange(topRow)
    }

    private var move: DiffMove {
        DiffMove(
            file: fileID,
            reveal: reveal,
            rows: rows.count,
            collapsed: collapsedAtomCount,
        )
    }
}

/// Held by `@State`'s reference, not its value, and deliberately not `@Observable`: only
/// reassigning `lastReportedTopRow` itself asks SwiftUI to re-render — mutating what it
/// points to does not.
private final class TopRowMemo {
    var id: String?
}

/// Everything one update can ask of the pane: the row to re-aim at, and the three ways that
/// changes.
///
/// The **row** is the obvious one. The **file** rides along because a file change must never
/// glide: the rows under the aim were replaced, so a pane travelling to the new one lands beside
/// where it was going.
///
/// The **collapsed count** is what a row id and a row count cannot see at all: a fold changes a
/// row's *height*, never the rows themselves, so re-aiming has to watch it separately. Re-aiming
/// on the count puts the folded hunk's banner back at the top edge, which is where the line that
/// stays has to end up.
private struct DiffMove: Equatable {
    let file: ChangedFile.ID?
    let reveal: DiffReveal?
    let rows: Int
    let collapsed: Int

    /// `onChange(initial: true)` opens with a call where nothing differs, and that first call is a
    /// reveal too: the pane still has to be aimed at whatever row is highlighted.
    func reveals(after previous: Self) -> Bool {
        self == previous
            || file != previous.file
            || reveal != previous.reveal
            || rows != previous.rows
            || collapsed != previous.collapsed
    }

    /// Whether the pane travels to the row rather than being placed on it — the only move that is
    /// a step rather than a correction.
    ///
    /// A **fold** is deliberately not one, even though it looks like a step: its own curve is
    /// already changing the content height, and an animated aim cannot be corrected against a
    /// layout that is still moving — the row lands beside where it was going (issue #133). The
    /// fold's motion is the lines collapsing; the re-aim underneath it is a placement.
    ///
    /// A file change and a re-read never glide for the same reason, one layer up: the rows under
    /// the aim were replaced.
    func glidesFrom(_ previous: Self) -> Bool {
        self != previous && file == previous.file && rows == previous.rows && collapsed == previous.collapsed
    }
}

private struct Placeholder: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(theme.fonts.message)
            .foregroundStyle(theme.colors.secondaryForeground)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.colors.paneBackground)
    }
}

private extension DiffPlaceholder {
    /// What a dead end says is a naming decision, so it stays in the view layer; which one the
    /// pane is at, is the state's call.
    var message: String {
        switch self {
        case .noFileSelected: "No file selected"
        case .noContentChanges: "No content changes"
        case .binaryFile: "Binary file not shown"
        case .diffUnavailable: "No text diff from GitHub"
        }
    }
}

#if DEBUG
import ReviewAdapterDemo

/// The file `mixedChanges` opens on — folders sort ahead of root files in the tree.
private let userStories = "docs/user-stories.md"

#Preview("First hunk highlighted · focused") {
    ThemedPreview { _ in
        DiffPreview(.mixedChanges, selecting: userStories)
    }
}

#Preview("Second hunk highlighted · focused") {
    ThemedPreview { _ in
        DiffPreview(.mixedChanges, selecting: userStories, highlighting: 1)
    }
}

#Preview("Second hunk highlighted · unfocused") {
    ThemedPreview { _ in
        DiffPreview(.mixedChanges, focus: .fileList, selecting: userStories, highlighting: 1)
    }
}

#Preview("First hunk viewed") {
    ThemedPreview { _ in
        DiffPreview(.mixedChanges, marks: .midReview, selecting: userStories, highlighting: 1)
    }
}

#Preview("Collapsed · every hunk viewed") {
    ThemedPreview { _ in
        DiffPreview(.mixedChanges, marks: .firstFileViewed, selecting: userStories)
    }
}

#Preview("Re-opened to look again · dark") {
    ThemedPreview(.dark) { _ in
        DiffPreview(
            .mixedChanges,
            marks: .midReview,
            selecting: userStories,
            highlighting: 1,
            expanded: true
        )
    }
}

#Preview("Widened context") {
    ThemedPreview { _ in
        DiffPreview(.mixedChanges, context: .lines(10), selecting: userStories)
    }
}

#Preview("Renamed with edits") {
    ThemedPreview { _ in
        DiffPreview(.movedFiles, selecting: "Sources/CodeReviewKit/Clients/RepositoryClient.swift")
    }
}

#Preview("Binary file") {
    ThemedPreview { _ in
        DiffPreview(
            .addedDeletedAndBinary,
            selecting: "App/CodeReview/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png"
        )
    }
}

#Preview("No file selected") {
    ThemedPreview { _ in
        DiffPreview(.clean, focus: .fileList)
    }
}

#Preview("Editing the first hunk") {
    ThemedPreview { _ in
        DiffPreview(.mixedChanges, selecting: userStories, editing: true)
    }
}

#Preview("Session outlives the diff") {
    ThemedPreview { _ in
        // The update removed every change: the editor renders from the session alone.
        DiffPreview(.mixedChanges, selecting: userStories, editing: true, orphaned: true)
    }
}

/// Every preview renders a real state's answers rather than hand-built rows, so no preview can show
/// a combination the review cannot produce. `noFileSelected` is the one state the app never composes
/// — `apply` always selects a file while there is one, and an empty review renders its own message —
/// and it is previewed anyway, because that is the case the pane falls back to.
private struct DiffPreview: View {
    private let state: DiffFeature.State
    @State private var scroll = DiffScroll()

    /// `highlighting` and `expanded` are the reviewer's own two routes into a diff: the hunk under
    /// the cursor, and the `descend` that opens a judged file to read its lines again.
    /// `editing` is the third layer, over the highlighted hunk (ADR-010).
    init(
        _ repository: DemoRepository,
        focus: ReviewFeature.Focus = .diff,
        context: DiffContext = .default,
        marks: DemoRepository.Marks = .none,
        selecting path: String? = nil,
        highlighting hunk: DiffHunk.ID = 0,
        expanded: Bool = false,
        editing: Bool = false,
        orphaned: Bool = false
    ) {
        var review = ReviewFeature.State.loaded(
            repository,
            focus: focus,
            context: context,
            marks: marks,
            selecting: path
        )
        review.diff.highlight(hunk)
        if expanded {
            review.diff.expandSelectedFile()
        }
        if editing {
            let content = review.diff.selectedFile.flatMap { repository.content(for: $0.path) }
                ?? FileText(lines: [], hasTrailingNewline: true)
            review.diff.editor.enterInsert(todo: false, hunkID: hunk, at: nil, content: content)
        }
        if orphaned {
            review.apply(ChangeSet(files: []))
        }
        state = review.diff
    }

    var body: some View {
        DiffView(
            placeholder: state.diffPlaceholder,
            rows: state.hunkContents,
            fileID: state.selectedFileID,
            reveal: state.diffReveal,
            collapsedAtomCount: state.collapsedAtomCount,
            scroll: $scroll
        )
        .frame(width: 720, height: 420)
    }
}
#endif
