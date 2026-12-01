import SwiftUI

/// A mark the index refused — a conflict mid-review, a held `index.lock`, a repository that
/// went away. The checkbox stayed where it was, so the banner is the only thing that says the
/// judgment was not recorded (ADR-009).
///
/// `EditFailureBanner`'s shell without the Copy affordance: a refused mark costs the reviewer no
/// text, only a press. Wording provisional, like every mark-refused message (ADR-007).
struct MarkFailureBanner: View {
    let content: MarkFailureContent
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.deletedStatus)
            Text("The mark was not recorded")
                .font(theme.fonts.bannerEmphasized)
                .foregroundStyle(theme.colors.codeForeground)
            Text(content.path)
                .font(theme.fonts.bannerEmphasized)
                .foregroundStyle(theme.colors.codeForeground)
                .lineLimit(1)
                .truncationMode(.head)
            Text(content.detail)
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
#Preview("Conflicted path") {
    ThemedPreview { _ in
        MarkFailureBanner(content: MarkFailureContent(
            path: "Sources/Merge.swift",
            detail: "it has unresolved merge conflicts."
        ))
        .frame(width: 720)
    }
}

#Preview("Index locked · dark") {
    ThemedPreview(.dark) { _ in
        MarkFailureBanner(content: MarkFailureContent(
            path: "README.md",
            detail: "Unable to create ‘.git/index.lock’: File exists."
        ))
        .frame(width: 720)
    }
}
#endif
