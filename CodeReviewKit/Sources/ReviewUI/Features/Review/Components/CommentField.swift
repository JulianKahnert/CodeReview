import SwiftUI

/// One box of prose. The text round-trips through the reducer, so what is typed here is reported
/// and what comes back is adopted — never re-assigned when it already matches, which would drop
/// the caret and the undo stack every keystroke (ADR-010).
struct CommentField: View {
    let text: String
    let font: Font
    let height: CGFloat
    let onChange: (String) -> Void
    @Environment(\.theme) private var theme
    @State private var buffer = ""

    /// Five lines, as a viewport rather than a limit: the box is exactly this tall whatever is in
    /// it, and the text scrolls inside it.
    static let fiveLines: CGFloat = 92

    var body: some View {
        TextEditor(text: $buffer)
            .font(font)
            .plainTextEditing()
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .frame(height: height)
            .background(theme.colors.paneBackground, in: .rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.colors.keycapBackground))
            .onAppear { buffer = text }
            .onChange(of: buffer) { _, typed in
                guard typed != text else { return }
                onChange(typed)
            }
            .onChange(of: text) { _, now in
                guard buffer != now else { return }
                buffer = now
            }
    }
}

#if DEBUG
#Preview("Empty and full") {
    ThemedPreview { theme in
        VStack(alignment: .leading, spacing: 12) {
            CommentField(text: "", font: theme.fonts.label, height: CommentField.fiveLines) { _ in }
            CommentField(text: CommentField.paragraphs, font: theme.fonts.label, height: CommentField.fiveLines) { _ in }
        }
        .padding(12)
        .background(theme.colors.paneBackground)
    }
}

#Preview("Empty and full · dark") {
    ThemedPreview(.dark) { theme in
        VStack(alignment: .leading, spacing: 12) {
            CommentField(text: "", font: theme.fonts.label, height: CommentField.fiveLines) { _ in }
            CommentField(text: CommentField.paragraphs, font: theme.fonts.label, height: CommentField.fiveLines) { _ in }
        }
        .padding(12)
        .background(theme.colors.paneBackground)
    }
}

private extension CommentField {
    /// Past five lines, which is the case the viewport exists for: the box stays this tall and the
    /// text scrolls inside it.
    static let paragraphs = """
        The retry evicts a task it no longer owns, so the dedupe stops working under load.

        Only the creator should clear the entry, and only while it still owns it.
        """
}
#endif
