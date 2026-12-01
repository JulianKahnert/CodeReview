import SwiftUI

/// An answered group's card with no rows in it: the card's own shape and fill, no bar, and one
/// quiet line where the rows would be.
struct ChooserPlaceholderCard: View {
    let text: String
    @Environment(\.theme) private var theme

    private static let cornerRadius: CGFloat = 10

    var body: some View {
        Text(text)
            .font(theme.fonts.label)
            .foregroundStyle(theme.colors.secondaryForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 16)
            .padding(.trailing, 14)
            .padding(.vertical, 10)
            .background(theme.colors.paneBackground)
            .overlay {
                RoundedRectangle(cornerRadius: Self.cornerRadius)
                    .strokeBorder(theme.colors.keycapBackground, lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius))
    }
}

#if DEBUG
#Preview("Placeholder card") {
    ThemedPreview { _ in
        VStack(alignment: .leading, spacing: 0) {
            ChooserGroupHeader(title: "Waiting", isFirst: true)
            ChooserPlaceholderCard(text: "Nothing is waiting on someone else")
        }
        .padding()
        .frame(width: 720)
    }
}
#endif
