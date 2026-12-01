import SwiftUI

/// Where a row sits in its group's card — which corners it rounds, and whether a divider follows.
struct ChooserCardPosition: Equatable {
    let isFirst: Bool
    let isLast: Bool

    init<ID: Equatable>(of id: ID, in ids: [ID]) {
        isFirst = ids.first == id
        isLast = ids.last == id
    }
}

/// A row drawn as its slice of the group's card. The bar has no rounding of its own: the card's
/// corners clip it, so the bars of adjacent rows run on as one edge.
struct ChooserCardSegment: ViewModifier {
    let bar: ChooserBar
    let position: ChooserCardPosition
    var isSelected = false
    @Environment(\.theme) private var theme

    private static let cornerRadius: CGFloat = 10
    private static let barWidth: CGFloat = 4
    private static let inset: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .padding(.leading, Self.inset)
            .padding(.trailing, 14)
            .padding(.vertical, 7)
            .background {
                ZStack {
                    theme.colors.paneBackground
                    if isSelected { theme.colors.selectionBackground }
                }
            }
            // An overlay rather than a row of its own, and it starts after the bar.
            .overlay(alignment: .bottom) {
                if !position.isLast {
                    theme.colors.keycapBackground
                        .frame(height: 1)
                        .padding(.leading, Self.inset)
                }
            }
            .overlay {
                CardSegmentOutline(position: position, cornerRadius: Self.cornerRadius)
                    .stroke(theme.colors.keycapBackground, lineWidth: 1)
            }
            // Over the outline, so the card's edge never draws across the bar.
            .overlay(alignment: .leading) {
                theme.colors.bar(for: bar)
                    .frame(width: Self.barWidth)
            }
            .clipShape(shape)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(cornerRadii: RectangleCornerRadii(
            topLeading: position.isFirst ? Self.cornerRadius : 0,
            bottomLeading: position.isLast ? Self.cornerRadius : 0,
            bottomTrailing: position.isLast ? Self.cornerRadius : 0,
            topTrailing: position.isFirst ? Self.cornerRadius : 0
        ))
    }
}

extension View {
    func chooserCardSegment(_ bar: ChooserBar, at position: ChooserCardPosition, isSelected: Bool = false) -> some View {
        modifier(ChooserCardSegment(bar: bar, position: position, isSelected: isSelected))
    }
}

#if DEBUG
#Preview("Card segments") {
    ThemedPreview { _ in
        let rows = RecentReviewContent.demoWithEveryBar
        VStack(spacing: 0) {
            ForEach(rows) { row in
                ChooserRow(content: row.row)
                    .chooserCardSegment(row.row.bar, at: ChooserCardPosition(of: row.id, in: rows.map(\.id)), isSelected: row.id == rows.first?.id)
            }
        }
        .padding()
        .frame(width: 720)
    }
}
#endif
