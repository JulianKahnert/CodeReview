import SwiftUI

/// A group's title, above its card and without a count.
struct ChooserGroupHeader: View {
    let title: String
    var isFirst = false
    @Environment(\.theme) private var theme

    var body: some View {
        Text(title)
            .font(theme.fonts.paneTitle)
            .foregroundStyle(theme.colors.codeForeground)
            .padding(.leading, 4)
            .padding(.top, isFirst ? 2 : 18)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

#if DEBUG
#Preview("Group header") {
    ThemedPreview { _ in
        VStack(spacing: 0) {
            ChooserGroupHeader(title: "Your Turn", isFirst: true)
            ChooserRow(content: OwnPullRequestContent.demoYourTurn[0].row)
            ChooserGroupHeader(title: "Waiting")
        }
        .padding()
        .frame(width: 720)
    }
}
#endif
