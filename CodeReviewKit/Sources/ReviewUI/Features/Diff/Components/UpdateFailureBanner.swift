import SwiftUI

/// Says that the review on screen is no longer known to be current, without taking it
/// away: a locked index or a folder that vanished must not turn a working review into
/// an error page (ADR-006). The wording is provisional.
struct UpdateFailureBanner: View {
    let detail: String
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.modifiedStatus)
            Text("Showing the last review")
                .font(theme.fonts.bannerEmphasized)
                .foregroundStyle(theme.colors.codeForeground)
            Text(detail)
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.secondaryForeground)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.sidebarBackground)
    }
}

#if DEBUG
#Preview("Index locked") {
    ThemedPreview { _ in
        UpdateFailureBanner(detail: "`git diff --name-status` failed with status 128: index.lock exists")
            .frame(width: 720)
    }
}

#Preview("Repository gone · dark") {
    ThemedPreview(.dark) { _ in
        UpdateFailureBanner(detail: "‘/Users/demo/Notes’ is not a git repository.")
            .frame(width: 720)
    }
}
#endif
