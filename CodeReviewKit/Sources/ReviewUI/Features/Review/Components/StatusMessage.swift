import SwiftUI

struct StatusMessage: View {
    let symbol: String
    let title: String
    let detail: String
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(theme.fonts.icon)
                .foregroundStyle(theme.colors.secondaryForeground)
            Text(title)
                .font(theme.fonts.title)
                .foregroundStyle(theme.colors.codeForeground)
            Text(detail)
                .font(theme.fonts.label)
                .foregroundStyle(theme.colors.secondaryForeground)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.paneBackground)
    }
}

#if DEBUG
#Preview("Clean local repository") {
    ThemedPreview { _ in
        StatusMessage(
            symbol: "checkmark.circle",
            title: "Nothing to review",
            detail: "The local repository matches HEAD."
        )
        .frame(width: 720, height: 300)
    }
}

#Preview("Load failure") {
    ThemedPreview { _ in
        StatusMessage(
            symbol: "exclamationmark.triangle",
            title: "Could not read the changes",
            detail: "‘/Users/demo/Notes’ is not a git repository."
        )
        .frame(width: 720, height: 300)
    }
}
#endif
