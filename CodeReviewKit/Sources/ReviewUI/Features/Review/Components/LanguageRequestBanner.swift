import SwiftUI

/// The offer under the jump bar for a file no lexer claims. A band inside the diff column, never a
/// popover: a popover is a window of its own, and it takes the keyboard off the review the moment
/// it opens (#130, ADR-013) — `TokenPromptFocusProofUITests` is what proved it.
struct LanguageRequestBanner: View {
    let content: LanguageRequestContent
    var onRequest: () -> Void = {}
    var onDismiss: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "paintbrush")
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.secondaryForeground)
            Text("No colour for \(content.fileExtension) files")
                .font(theme.fonts.bannerEmphasized)
                .foregroundStyle(theme.colors.codeForeground)
            Text("There is no lexer for them yet, so they read as plain text.")
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.secondaryForeground)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            // The ellipsis is the promise: a mail draft follows the button, nothing is sent.
            Button("Request Support…", action: onRequest)
            Button("Not Now", action: onDismiss)
        }
        // The review is the one focusable surface: a control here that could take first responder
        // would compete with it for every following key (#130, #157).
        .focusable(false)
        .controlSize(.small)
        .font(theme.fonts.banner)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.sidebarBackground)
    }
}

#if DEBUG
#Preview("Language request") {
    ThemedPreview { _ in LanguageRequestBannerStates() }
}

#Preview("Language request · dark") {
    ThemedPreview(.dark) { _ in LanguageRequestBannerStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`): the shortest
/// extension the band will meet and a long one, at the width the diff column gives it.
struct LanguageRequestBannerStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            LanguageRequestBanner(content: LanguageRequestContent(fileExtension: ".rb"))
            Divider()
            LanguageRequestBanner(content: LanguageRequestContent(fileExtension: ".dockerfile"))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.paneBackground)
    }
}
#endif
