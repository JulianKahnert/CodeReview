import SwiftUI

/// The glass bar at the diff column's foot: one static row of hints for the context the keyboard
/// is in. Renders the chips it is handed — which keys they are and what they say belongs to
/// `KeyLegend` (ADR-008).
struct HintBar: View {
    let chips: [KeyLegend.Chip]
    /// A chip that is also a pointer path reports the press its cap shows, exactly as the
    /// key would — the bar never decides what that press means (ADR-008).
    let onPress: (KeyInput) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 9) {
            ForEach(chips) { chip in
                if let press = chip.press {
                    Button { onPress(press) } label: { caps(of: chip) }
                        .buttonStyle(.plain)
                        // The review is the one focusable surface (see `ReviewView`): a chip that
                        // could take the keyboard would answer `Space` with its own press.
                        .focusable(false)
                } else {
                    caps(of: chip)
                }
            }
            // The bar spans the diff column whatever it carries, so switching context cannot
            // resize it — and the empty trailing edge stays void until there is a mode to name
            // there (ADR-005).
            Spacer(minLength: 0)
        }
        // Height comes from the one text style plus this padding, never from the content:
        // switching context must not move the bar.
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: .rect(cornerRadius: 10))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func caps(of chip: KeyLegend.Chip) -> some View {
        HStack(spacing: 4) {
            ForEach(chip.caps, id: \.self) { cap in
                KeyCap(cap: cap)
            }
            Text(chip.label)
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
                .lineLimit(1)
        }
    }
}

#if DEBUG
#Preview("Every context") {
    ThemedPreview { _ in HintBarContexts() }
}

#Preview("Every context · dark") {
    ThemedPreview(.dark) { _ in HintBarContexts() }
}

/// All four rows in one canvas, rendered by the preview above and by the snapshot suite (see
/// `ComponentCatalog`): the band must be exactly as tall in each, and a row that grew shows up
/// as a pixel difference rather than being noticed by eye on a live window.
struct HintBarContexts: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(HintContext.allCases, id: \.self) { context in
                HintBar(chips: KeyLegend.review.row(for: context)) { _ in }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.paneBackground)
    }
}
#endif
