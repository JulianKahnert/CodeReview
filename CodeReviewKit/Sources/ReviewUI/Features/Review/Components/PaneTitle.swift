import SwiftUI

/// The diff column's own label, for the states with no file to name it by. Emphasised while that
/// column has the keyboard, by weight at an unchanged size, so the band cannot resize (ADR-003).
struct PaneTitle: View {
    let text: String
    let isFocused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text)
            .font(theme.fonts.title(isFocused: isFocused))
            .foregroundStyle(theme.colors.title(isFocused: isFocused))
            .lineLimit(1)
    }
}

#if DEBUG
#Preview("Focused and unfocused") {
    ThemedPreview { _ in
        VStack(alignment: .leading, spacing: 8) {
            PaneTitle(text: "Diff", isFocused: true)
            PaneTitle(text: "Diff", isFocused: false)
        }
        .padding(12)
    }
}
#endif
