import SwiftUI

/// How many comments hang somewhere: on a line of the diff, on a hunk's banner, on a row of the
/// tree, on the jump bar. A capsule carrying the bubble and the number, and no word at all — the
/// sidebar is 260 pt wide and already carries a status letter, a name and a checkbox.
struct CommentCount: View {
    let count: Int
    /// One of them is the reviewer's own and still unpublished, which the colour says.
    var hasDraft = false
    /// Every one of them is resolved: the bubble carries a check and fades back, so a settled file
    /// does not read as one with work left (`CommentTally`).
    var isResolved = false
    /// The mouse's way to what `c` reaches; without one the chip is a label (ADR-008).
    var onOpen: (() -> Void)?
    @Environment(\.theme) private var theme

    var body: some View {
        if let onOpen {
            Button(action: onOpen) { chip }
                .buttonStyle(.plain)
                // The review is the one focusable surface (see `ReviewView`): a chip that could
                // take the keyboard would answer `Space` with its own press.
                .focusable(false)
                .help("Show the comments")
        } else {
            chip
        }
    }

    private var chip: some View {
        HStack(spacing: 3) {
            Image(systemName: isResolved ? Self.symbol(isResolved: true) : "bubble.left.fill")
            Text("\(count)")
        }
        .font(theme.fonts.caption)
        .foregroundStyle(theme.colors.commentMarker(hasDraft: hasDraft))
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(theme.colors.keycapBackground, in: .capsule)
        .opacity(theme.metrics.dimming(isViewed: isResolved))
        .accessibilityLabel(Self.label(count: count, isResolved: isResolved))
    }

    /// The gutter's glyph, shared so a resolved line and a resolved file row carry the same check.
    static func symbol(isResolved: Bool) -> String {
        isResolved ? "checkmark.bubble.fill" : "text.bubble.fill"
    }

    private static func label(count: Int, isResolved: Bool) -> String {
        let noun = count == 1 ? "comment" : "comments"
        return isResolved ? "\(count) resolved \(noun)" : "\(count) \(noun)"
    }
}

#if DEBUG
#Preview("Counts") {
    ThemedPreview { _ in CommentCountStates() }
}

#Preview("Counts · dark") {
    ThemedPreview(.dark) { _ in CommentCountStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`): the chip in
/// the states the review puts it in — a published thread, several of them, one holding the
/// reviewer's own unsent remark, and threads that are all resolved.
struct CommentCountStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CommentCount(count: 1)
            CommentCount(count: 4)
            CommentCount(count: 1, hasDraft: true)
            CommentCount(count: 2, hasDraft: true) {}
            CommentCount(count: 3, isResolved: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(theme.colors.paneBackground)
    }
}
#endif
