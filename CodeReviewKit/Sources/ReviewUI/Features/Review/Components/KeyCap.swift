import SwiftUI

/// One key as the hint surfaces print it. Always `Text` in the one keycap face, never an
/// SF Symbol: a symbol's baseline metrics differ from text's and would move the hint bar's
/// line box as the row changes.
struct KeyCap: View {
    let cap: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(cap)
            .font(theme.fonts.keycap)
            .foregroundStyle(theme.colors.codeForeground)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(theme.colors.keycapBackground, in: .rect(cornerRadius: 3))
    }
}

#if DEBUG
#Preview("Every cap in the keymap") {
    ThemedPreview { theme in
        FlowOfCaps()
            .padding(12)
            .background(theme.colors.sidebarBackground)
    }
}

#Preview("Every cap in the keymap · dark") {
    ThemedPreview(.dark) { theme in
        FlowOfCaps()
            .padding(12)
            .background(theme.colors.sidebarBackground)
    }
}

/// Every cap the review binds, so a glyph that renders badly in one face is visible without
/// hunting for the context that shows it. Read off the keymap rather than the legend: a cap
/// exists because a key is bound.
private struct FlowOfCaps: View {
    var body: some View {
        HStack(spacing: 6) {
            ForEach(ReviewFeature.keymap.keys.map(\.cap).sorted(), id: \.self) { cap in
                KeyCap(cap: cap)
            }
        }
    }
}
#endif
