import SwiftUI

/// What the bars' colours mean, once, under the cards.
struct ChooserLegend: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            entry("Open", .state(.open))
            entry("Draft", .state(.draft))
            entry("Merged", .state(.merged))
            entry("Closed", .state(.closed))
            entry("Local", .local)
        }
        .font(theme.fonts.caption)
        .foregroundStyle(theme.colors.secondaryForeground)
        .padding(.leading, 4)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func entry(_ title: String, _ bar: ChooserBar) -> some View {
        HStack(spacing: 6) {
            Capsule()
                .fill(theme.colors.bar(for: bar))
                .frame(width: 4, height: 12)
            Text(title)
        }
    }
}

#if DEBUG
#Preview("Legend") {
    ThemedPreview { _ in
        ChooserLegend()
            .padding()
            .frame(width: 480)
    }
}

#Preview("Legend · dark") {
    ThemedPreview(.dark) { _ in
        ChooserLegend()
            .padding()
            .frame(width: 480)
    }
}
#endif
