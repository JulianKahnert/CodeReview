import AppKit
import SwiftUI

/// A refused commit ends the session but must not cost the reviewer their text — Copy
/// carries the rejected buffer out (ADR-010). Wording provisional: whether the banner names
/// the file, the reason or only the fact is a call to make after a real refusal.
struct EditFailureBanner: View {
    let content: EditFailureContent
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.deletedStatus)
            Text("The edit was not applied")
                .font(theme.fonts.bannerEmphasized)
                .foregroundStyle(theme.colors.codeForeground)
            Text(content.detail)
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.secondaryForeground)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let rejectedBuffer = content.rejectedBuffer {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(rejectedBuffer, forType: .string)
                }
                .buttonStyle(.plain)
                .font(theme.fonts.bannerEmphasized)
                .foregroundStyle(theme.colors.focus)
                .help("Copy the rejected text")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.sidebarBackground)
    }
}

#if DEBUG
#Preview("Conflicted, with the rejected text") {
    ThemedPreview { _ in
        EditFailureBanner(content: EditFailureContent(
            detail: "‘docs/user-stories.md’ changed while it was being edited.",
            rejectedBuffer: "## Vision\n\nOne keyboard-driven review surface."
        ))
        .frame(width: 720)
    }
}

#Preview("Unrepresentable · dark") {
    ThemedPreview(.dark) { _ in
        EditFailureBanner(content: EditFailureContent(
            detail: "‘Legacy.txt’ cannot be edited here.",
            rejectedBuffer: "let name = \"new\""
        ))
        .frame(width: 720)
    }
}
#endif
