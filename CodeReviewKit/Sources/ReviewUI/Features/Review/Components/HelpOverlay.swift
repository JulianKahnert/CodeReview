import SwiftUI

/// The whole keymap, listed over the dimmed panes. `Text` all the way down and never
/// `.focusable()`: the review owns one focusable surface, and a second one would take the
/// keys the overlay is describing (ADR-008).
struct HelpOverlay: View {
    let columns: (leading: [KeyLegend.Section], trailing: [KeyLegend.Section])
    let onClose: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            // A filled rectangle rather than an opacity modifier over the panes, because it
            // also has to swallow the clicks that would otherwise reach the controls it
            // covers.
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
            GeometryReader { proxy in
                ScrollView(.vertical) {
                    card
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(28)
                        // Centred while the listing fits, and scrolled rather than clipped
                        // once the window is too short for it — which a plain scroll view
                        // buys by anchoring the card to the top of every window instead.
                        .frame(minHeight: proxy.size.height, alignment: .center)
                        .contentShape(Rectangle())
                        // The overlay answers to no key of its own, so the pointer needs a
                        // way out that is not the keyboard.
                        .onTapGesture(perform: onClose)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        // The backdrop keeps the pointer off the panes it covers; without this, VoiceOver
        // would walk straight into them and into the controls the review has just silenced.
        .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Keyboard Shortcuts")
                .font(theme.fonts.title)
                .foregroundStyle(theme.colors.codeForeground)
            HStack(alignment: .top, spacing: 36) {
                column(columns.leading)
                column(columns.trailing)
            }
        }
        .padding(24)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .shadow(radius: 20, y: 6)
    }

    /// One `Grid` per column, not one per section: the caps column is then the same width
    /// down the whole column, so the labels line up across its headings too.
    private func column(_ sections: [KeyLegend.Section]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(sections) { section in
                GridRow {
                    Text(section.title)
                        .font(theme.fonts.paneTitle)
                        .foregroundStyle(theme.colors.secondaryForeground)
                        .padding(.top, section == sections.first ? 0 : 10)
                        .gridCellColumns(2)
                }
                ForEach(section.chips) { chip in
                    GridRow {
                        HStack(spacing: 4) {
                            ForEach(chip.caps, id: \.self) { cap in
                                KeyCap(cap: cap)
                            }
                        }
                        // Wraps rather than truncates: a row cut short documents a key nobody can read.
                        Text(chip.label)
                            .font(theme.fonts.label)
                            .foregroundStyle(theme.colors.codeForeground)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("Over the review") {
    PreviewCatalog.screen(.mixedChanges, help: true).view
}

#Preview("Over the review · dark") {
    PreviewCatalog.screen(.mixedChanges, .dark, help: true).view
}
#endif
