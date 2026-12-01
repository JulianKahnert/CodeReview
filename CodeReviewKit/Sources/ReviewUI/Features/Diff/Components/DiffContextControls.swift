import Models
import SwiftUI

struct DiffContextControls: View {
    let content: DiffContextSteps
    let onChange: (DiffContext.Change) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Button {
                onChange(.narrow)
            } label: {
                Image(systemName: "text.badge.minus")
            }
            .disabled(!content.canNarrow)
            .help("Narrow the diff context")

            Button {
                onChange(.widen)
            } label: {
                Image(systemName: "text.badge.plus")
            }
            .disabled(!content.canWiden)
            .help("Widen the diff context")

            Button {
                onChange(.full)
            } label: {
                Image(systemName: "arrow.up.and.down.text.horizontal")
            }
            .disabled(!content.canShowWholeFile)
            .foregroundStyle(theme.colors.contextControl(isActive: content.isShowingWholeFile))
            .help("Show the entire file")
        }
        // `.plain`, not the mock's `.borderless`: a borderless button takes the keyboard whatever
        // is asked of it, and `Space` then reaches it behind an open layer (ADR-008).
        .buttonStyle(.plain)
        // The review is the one focusable surface (see `ReviewView`): a button that could take
        // the keyboard would answer `Space` itself.
        .focusable(false)
        // Matches the jump bar's own text size, so the buttons cannot make the band taller than
        // the path beside them.
        .font(theme.fonts.label)
        .foregroundStyle(theme.colors.secondaryForeground)
    }
}

#if DEBUG
#Preview("Default") {
    ThemedPreview { theme in
        DiffContextControls(content: DiffContextSteps(context: .default)) { _ in }
            .padding(8)
            .background(theme.colors.sidebarBackground)
    }
}

#Preview("One line · narrow disabled") {
    ThemedPreview { theme in
        DiffContextControls(content: DiffContextSteps(context: .lines(DiffContext.minimum))) { _ in }
            .padding(8)
            .background(theme.colors.sidebarBackground)
    }
}

#Preview("Whole file · the toggle on, both steps disabled") {
    ThemedPreview { theme in
        DiffContextControls(content: DiffContextSteps(context: .full)) { _ in }
            .padding(8)
            .background(theme.colors.sidebarBackground)
    }
}

#endif
