import SwiftUI

/// How much of the review is done, at the trailing end of the window's toolbar (*Marks and
/// progress*). Fixed bar width and monospaced digits: the item must not resize as the count climbs,
/// or the items beside it would shift as the reviewer works. Nothing here is focusable.
struct ReviewProgress: View {
    let content: ReviewProgressContent
    @Environment(\.theme) private var theme

    private static let barWidth: CGFloat = 44

    var body: some View {
        HStack(spacing: 6) {
            Text("\(content.viewed)/\(content.total) viewed")
                .font(theme.fonts.progress)
                .foregroundStyle(theme.colors.secondaryForeground)
            ProgressView(value: Double(content.viewed), total: Double(max(content.total, 1)))
                .progressViewStyle(.linear)
                .tint(theme.colors.viewedIndicator)
                .frame(width: Self.barWidth)
        }
        // The compact fraction is what fits a toolbar's centre; the sentence is for VoiceOver.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(content.viewed) of \(content.total) files viewed")
    }
}

#if DEBUG
#Preview("States") {
    ThemedPreview { _ in ReviewProgressStates() }
}

/// Rendered by the preview above and by the snapshot suite (see `ComponentCatalog`).
struct ReviewProgressStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ReviewProgress(content: ReviewProgressContent(viewed: 0, total: 12))
            ReviewProgress(content: ReviewProgressContent(viewed: 7, total: 12))
            ReviewProgress(content: ReviewProgressContent(viewed: 12, total: 12))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(12)
        .background(theme.colors.sidebarBackground)
    }
}
#endif
