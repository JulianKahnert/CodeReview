import SwiftUI

/// The card's border, drawn per row: the two sides always, the top only on the first row and the
/// bottom only on the last, so the rows between add no line of their own.
struct CardSegmentOutline: Shape {
    let position: ChooserCardPosition
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: 0.5, dy: 0)
        let top = position.isFirst ? cornerRadius : 0
        let bottom = position.isLast ? cornerRadius : 0
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - bottom))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + top))
        if position.isFirst {
            path.addArc(
                tangent1End: CGPoint(x: rect.minX, y: rect.minY + 0.5),
                tangent2End: CGPoint(x: rect.minX + top, y: rect.minY + 0.5),
                radius: top
            )
            path.addLine(to: CGPoint(x: rect.maxX - top, y: rect.minY + 0.5))
            path.addArc(
                tangent1End: CGPoint(x: rect.maxX, y: rect.minY + 0.5),
                tangent2End: CGPoint(x: rect.maxX, y: rect.minY + top),
                radius: top
            )
        } else {
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottom))
        if position.isLast {
            path.addArc(
                tangent1End: CGPoint(x: rect.maxX, y: rect.maxY - 0.5),
                tangent2End: CGPoint(x: rect.maxX - bottom, y: rect.maxY - 0.5),
                radius: bottom
            )
            path.addLine(to: CGPoint(x: rect.minX + bottom, y: rect.maxY - 0.5))
            path.addArc(
                tangent1End: CGPoint(x: rect.minX, y: rect.maxY - 0.5),
                tangent2End: CGPoint(x: rect.minX, y: rect.maxY - bottom),
                radius: bottom
            )
        }
        return path
    }
}

#if DEBUG
#Preview("Card outline") {
    ThemedPreview { theme in
        let ids = RecentReviewContent.demo.map(\.id)
        VStack(spacing: 0) {
            ForEach(ids, id: \.self) { id in
                CardSegmentOutline(position: ChooserCardPosition(of: id, in: ids), cornerRadius: 10)
                    .stroke(theme.colors.keycapBackground, lineWidth: 1)
                    .frame(height: 44)
            }
        }
        .padding()
        .frame(width: 480)
    }
}
#endif
