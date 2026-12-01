import Models
import SwiftUI

/// The toolbar's leading affordance: which of the four states the pull request is in, and the
/// door to the card that says the rest (ADR-006). A circle-stroked glyph rather than a pill,
/// because a toolbar item is read at a glance and the card behind it carries the words.
///
/// The state is carried by colour **and** by the accessibility label, never by colour alone
/// — the glyph is the same in all four.
struct PullRequestBadge: View {
    let state: PullRequestFacts.State
    let onOpen: () -> Void
    @Environment(\.theme) private var theme

    private static let border: CGFloat = 1.5

    var body: some View {
        Button(action: onOpen) {
            ZStack {
                Circle()
                    .strokeBorder(theme.colors.state(for: state), lineWidth: Self.border)
                Image(systemName: "arrow.trianglehead.pull")
                    .font(theme.fonts.caption.weight(.semibold))
                    .foregroundStyle(theme.colors.state(for: state))
            }
            .frame(width: theme.metrics.toolbarGlyph, height: theme.metrics.toolbarGlyph)
        }
        // The review is the one focusable surface (see `ReviewView`): a chip that could take the
        // keyboard would answer `Space` with its own press instead of marking the hunk viewed.
        .focusable(false)
        .help("Pull Request Info")
        .accessibilityLabel("\(state.label) pull request — show info")
    }
}

#if DEBUG
#Preview("Every state") {
    ThemedPreview { _ in PullRequestBadgeStates() }
}

#Preview("Every state · dark") {
    ThemedPreview(.dark) { _ in PullRequestBadgeStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`): the badge
/// in all four states, which is the only place its four tints are visible side by side.
struct PullRequestBadgeStates: View {
    @Environment(\.theme) private var theme

    private static let states: [PullRequestFacts.State] = [.draft, .open, .merged, .closed]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Self.states, id: \.self) { state in
                PullRequestBadge(state: state) {}
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.paneBackground)
    }
}
#endif
