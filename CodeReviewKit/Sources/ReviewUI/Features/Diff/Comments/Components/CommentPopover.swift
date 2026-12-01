import SwiftUI

/// Presents the comment surface as a popover, anchored at whatever it is attached to — the
/// commented row, or the pane where that thread has no row.
///
/// Presentation and nothing else: every pixel it shows belongs to `CommentThreadCard` and
/// `CommentComposer`, which is what buys back the reference image a separate window costs. What the
/// presentation must not re-decide is `Esc`, so the card refuses the interactive dismissal and every
/// way out goes through the reducer.
struct CommentPopover: View {
    let content: CommentContent
    let onBodyChange: (String) -> Void
    let onSuggestionChange: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        // A zero-size view: it exists to be the rectangle the popover points at.
        Color.clear
            .frame(width: 1, height: 1)
            // Constant on purpose: a dismissal this app did not ask for has nowhere to be written
            // back, so it would show as a card gone from a layer the reducer still holds open,
            // rather than being papered over by a re-presentation.
            .popover(isPresented: .constant(true), arrowEdge: .bottom) { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            CommentThreadCard(content: content)
            if let draft = content.draft {
                Divider()
                CommentComposer(
                    content: draft,
                    onBodyChange: onBodyChange,
                    onSuggestionChange: onSuggestionChange
                )
            }
        }
        // One width for the card, so an entry spans it rather than stopping at the length of the
        // remark in it. The card owns this measurement; nothing lines up with it.
        .frame(width: 380, alignment: .leading)
        .padding(.vertical, 4)
        // A presented view is a root of its own: neither the theme nor the review's own key
        // handling reaches it from the pane it was anchored in.
        .environment(\.theme, theme)
        .interactiveDismissDisabled()
    }
}
