import Models
import SwiftUI
import TipKit

/// The row above a part's lines: git's own line range, the enclosing declaration it names, the
/// threads inside, and the checkbox, with the cursor bar down its leading edge.
///
/// One viewport wide and pinned there (ADR-003): the pane scrolls sideways, and a banner as wide
/// as the widest line would park its checkbox outside the window.
struct HunkHeaderRow: View {
    let content: HunkContent
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            // The gap sits after the bar, so the banner reserves the same width as the body
            // below it and the heading does not shift when the cursor arrives.
            CursorBar(selection: content.selection, isFlush: true)
                .padding(.trailing, theme.metrics.cursorGap)
            HStack(spacing: 8) {
                // Wrapping it makes the banner's height unstable, and the pane reports a page of
                // 37pt while it settles — the line cursor then scrolls on a row already on screen.
                Text(content.lineRange)
                    .lineLimit(1)
                if let heading = content.heading {
                    Text(heading)
                        .lineLimit(1)
                        .foregroundStyle(theme.colors.hunkHeading)
                }
                Spacer(minLength: 0)
                // Every thread inside the part, the ones with no row of their own included — which is the
                // only place they are counted in the diff at all.
                if content.commentCount > 0 {
                    CommentCount(count: content.commentCount, hasDraft: content.hasDraft, isResolved: content.commentsResolved)
                }
                // A checkbox here would claim `Space` does something it refuses (ADR-007) — the word
                // says why there is nothing to check off instead.
                if content.isIndexResidue {
                    Text("Staged, not on disk")
                        .font(theme.fonts.caption)
                        .foregroundStyle(theme.colors.secondaryForeground)
                } else {
                    ViewedCheckbox(state: content.mark)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
        }
        .font(theme.fonts.code)
        .foregroundStyle(theme.colors.hunkHeaderForeground)
        .background(theme.colors.hunkHeader(for: content.selection))
        .pinnedToViewport()
        .popoverTip(Self.tourTip(for: content.tourStep), arrowEdge: .leading)
    }

    /// `content.tourStep` is already resolved to at most one live step; this only picks the
    /// concrete `Tip` type it names.
    private static func tourTip(for step: TourStep?) -> (any Tip)? {
        switch step {
        case .hunkMode:
            return HunkModeTip()

        case .lineMode:
            return LineModeTip()

        case .openRepository, .welcome, .fileMode, .pullRequestInfo, nil:
            return nil
        }
    }
}

#if DEBUG
#Preview("With heading") {
    ThemedPreview { _ in
        HunkHeaderRow(content: HunkContent(
            filename: "a.txt",
            hunkID: 0,
            lineRange: "@@ -12,5 +12,6 @@",
            heading: "enum WorkingTreeEdit {",
            mark: .unviewed
        ))
        .frame(width: 720)
    }
}

#Preview("States") {
    ThemedPreview { _ in HunkHeaderStates() }
}

#Preview("States · dark") {
    ThemedPreview(.dark) { _ in HunkHeaderStates() }
}

/// "viewed · selected · focused" is the combination no screen case shows — the checkbox has to
/// stay legible over the selection tint; "no heading" proves the banner is never blank (#169).
struct HunkHeaderStates: View {
    @Environment(\.theme) private var theme

    private static let states: [(
        label: String,
        heading: String?,
        range: String,
        mark: MarkState,
        selection: SelectionState,
        isIndexResidue: Bool
    )] = [
        ("unviewed", "unviewed", "@@ -12,5 +12,6 @@", .unviewed, .unselected, false),
        ("viewed", "viewed", "@@ -30,3 +31,4 @@", .viewed, .unselected, false),
        ("partly staged", "partly staged", "@@ -48,7 +50,7 @@", .partiallyViewed, .unselected, false),
        ("selected · unfocused", "selected · unfocused", "@@ -60,2 +63,2 @@", .unviewed, .inactive, false),
        ("selected · focused", "selected · focused", "@@ -70,4 +74,5 @@", .unviewed, .active, false),
        ("viewed · selected · focused", "viewed · selected · focused", "@@ -80,1 +85,1 @@", .viewed, .active, false),
        ("no heading", nil, "@@ -90,6 +96,6 @@", .unviewed, .unselected, false),
        ("residue", "residue", "@@ -100,2 +107,3 @@", .unviewed, .unselected, true)
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.states, id: \.label) { state in
                HunkHeaderRow(content: HunkContent(
                    filename: "a.txt",
                    hunkID: 0,
                    lineRange: state.range,
                    heading: state.heading,
                    mark: state.mark,
                    selection: state.selection,
                    isIndexResidue: state.isIndexResidue
                ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.paneBackground)
    }
}
#endif
