import SwiftUI
import TipKit

/// The guided tour's one surface of its own: `WelcomeTip` inside the same backdrop-plus-card
/// shape `HelpOverlay` uses. The other four steps are TipKit's own popovers; this is the only one
/// with no anchor to point at, since it opens before the reviewer has made a single move.
struct TourWelcomeCard: View {
    /// Reports the press the backdrop's tap stands for — `Esc` — never the meaning, the same rule
    /// `InfoOverlay`'s close button follows.
    let onClose: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
                .onTapGesture(perform: onClose)
            TipView(WelcomeTip())
                // TipKit's own fill is translucent, and over the dimmed panes the card read as a
                // hole in them rather than as a surface.
                .tipBackground(theme.colors.paneBackground)
                .tipCornerRadius(16)
                // The close button takes the keyboard focus ring, which on a card that silences
                // every key but `Esc` points at the one control nothing needs to reach.
                .focusEffectDisabled()
                .frame(maxWidth: 420)
                .shadow(radius: 20, y: 6)
        }
        .accessibilityAddTraits(.isModal)
    }
}

#if DEBUG
#Preview("Welcome") {
    ThemedPreview { _ in TourWelcomeCard {} }
}

#Preview("Welcome · dark") {
    ThemedPreview(.dark) { _ in TourWelcomeCard {} }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`).
struct TourWelcomeCardStates: View {
    var body: some View {
        TourWelcomeCard {}
    }
}
#endif
