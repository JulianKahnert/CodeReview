import Models
import SwiftUI

/// The keyboard cursor, in both panes: a bar down the leading edge of the selected file
/// row, and of every row of the highlighted hunk (ADR-003).
struct CursorBar: View {
    let selection: SelectionState
    /// A bar at the leading edge of the surface it marks sits flush; one inside a card's own
    /// chrome keeps the gap, or the bar and the card's edge read as one thick line (ADR-003).
    var isFlush = false
    @Environment(\.theme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.colors.cursor(for: selection))
            .frame(width: theme.metrics.cursorWidth)
            .padding(.leading, isFlush ? 0 : theme.metrics.cursorGap)
    }
}

#if DEBUG
#Preview("States") {
    ThemedPreview { _ in CursorBarStates() }
}

/// Rendered by the preview above and by the snapshot suite (see `ComponentCatalog`).
struct CursorBarStates: View {
    @Environment(\.theme) private var theme

    private static let states: [(label: String, selection: SelectionState)] = [
        ("focused · active", .active),
        ("unfocused · active", .inactive),
        ("inactive", .unselected)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Self.states, id: \.label) { state in
                HStack(spacing: 0) {
                    CursorBar(selection: state.selection)
                    Text(state.label)
                        .font(theme.fonts.label)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.colors.paneBackground)
    }
}
#endif
