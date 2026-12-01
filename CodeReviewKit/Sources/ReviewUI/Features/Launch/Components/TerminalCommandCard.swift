import Models
import SwiftUI

/// CodeReview ▸ Copy Terminal Command…'s card (*Open reviews from the terminal*, ADR-011).
///
/// The backdrop is the token prompt's, which is the shortcuts overlay's, so every layer this app
/// puts over its content reads as one language — and an overlay rather than an alert or a sheet
/// for ADR-013's reason: both are windows of their own, which the snapshot strategy cannot
/// capture.
struct TerminalCommandCard: View {
    let didCopyCommand: Bool
    let onCopy: () -> Void
    let onDone: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
            TerminalCommandForm(didCopyCommand: didCopyCommand, onCopy: onCopy, onDone: onDone)
        }
        .accessibilityAddTraits(.isModal)
    }
}

/// The card on its own, so a component snapshot can render both of its states without a backdrop
/// behind each one (see `ComponentCatalog`).
struct TerminalCommandForm: View {
    var didCopyCommand = false
    var onCopy: () -> Void = {}
    var onDone: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Open reviews from the terminal")
                .font(theme.fonts.title)
                .foregroundStyle(theme.colors.codeForeground)
            aliasRow
            Text("The line goes into `~/.zshrc`; every new terminal then opens the current repository with `codereview .`")
                .font(theme.fonts.label)
                .foregroundStyle(theme.colors.secondaryForeground)
                .frame(width: 480, alignment: .leading)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // `Esc` closes it too, exactly as the other two cards' Cancel does.
                Button("Done", action: onDone)
                    .keyboardShortcut(.cancelAction)
            }
            .frame(width: 480)
        }
        .padding(24)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .shadow(radius: 20, y: 6)
    }

    /// The line to paste, clickable so it goes onto the pasteboard rather than being retyped from
    /// a screenshot of a dialog — the token prompt's `gh auth token` row, one screen over.
    private var aliasRow: some View {
        CommandRow(command: TerminalCommand.alias, didCopy: didCopyCommand, onCopy: onCopy)
            .frame(width: 480, alignment: .leading)
    }
}

#if DEBUG
#Preview("Terminal command") {
    ThemedPreview { _ in
        TerminalCommandCard(didCopyCommand: false, onCopy: {}, onDone: {})
            .frame(width: 700, height: 400)
    }
}

#Preview("Terminal command · dark") {
    ThemedPreview(.dark) { _ in TerminalCommandStates() }
}

/// Both states the row has, rendered by the preview above and by the snapshot suite (see
/// `ComponentCatalog`).
struct TerminalCommandStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            TerminalCommandForm()
            TerminalCommandForm(didCopyCommand: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(theme.colors.sidebarBackground)
    }
}
#endif
