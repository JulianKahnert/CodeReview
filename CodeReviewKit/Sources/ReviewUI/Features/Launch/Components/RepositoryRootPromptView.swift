import Models
import SwiftUI

/// The card that announces the second folder panel over the dimmed app (issue #48 §4). The panel
/// used to arrive on its own, which read as a second dialog out of nowhere — so the reason comes
/// first, and the panel only after it is agreed to.
///
/// The backdrop is the token prompt's, which is the shortcuts overlay's, so every layer this app
/// puts over its content reads as one language — and an overlay rather than an alert or a sheet for
/// ADR-013's reason: both are windows of their own, which the snapshot strategy cannot capture.
struct RepositoryRootPromptView: View {
    let needed: LaunchFeature.RepositoryRootPrompt.Needed
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
            RepositoryRootPromptForm(needed: needed, onConfirm: onConfirm, onCancel: onCancel)
        }
        .accessibilityAddTraits(.isModal)
    }
}

/// The card on its own, so a component snapshot can render both wordings without a backdrop behind
/// each one (see `ComponentCatalog`).
struct RepositoryRootPromptForm: View {
    /// Which folder is still missing. The reducer resolved the case; naming it is this layer's, the
    /// same split the panel behind it works under.
    let needed: LaunchFeature.RepositoryRootPrompt.Needed
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("One more folder")
                    .font(theme.fonts.title)
                    .foregroundStyle(theme.colors.codeForeground)
                Text(reason)
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    .frame(width: 360, alignment: .leading)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // `Esc` declines, exactly as cancelling the panel behind it does. App-dialog
                // territory rather than the review's keymap, as the other two cards are.
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                // The ellipsis is the promise this card exists to make: a panel follows the
                // button, it does not open the review (ADR-011's reasoning, one layer up).
                Button("Choose Repository…", action: onConfirm)
            }
            .frame(width: 360)
        }
        .padding(24)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .shadow(radius: 20, y: 6)
    }

    /// Why the review cannot open on the folder that was chosen — the card's whole point. It says
    /// *why* another folder is needed; the panel behind it says *what to pick*, so the two sentences
    /// do not repeat each other. The rule in the second half is deliberately the same in both cases:
    /// it is one fact about the app, and a reviewer who meets both should recognise it.
    private var reason: String {
        switch needed {
        case .theRootAbove:
            "This folder is inside a repository. A review reads only the folders it has been "
                + "given, so the repository needs to be chosen too."

        case .theMainRepository:
            "This folder is a worktree or a submodule, and its git data lives in another "
                + "repository. A review reads only the folders it has been given, so that "
                + "repository needs to be chosen too."
        }
    }
}

#if DEBUG
#Preview("Repository root prompt") {
    ThemedPreview { _ in
        RepositoryRootPromptView(
            needed: .theRootAbove(URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)),
            onConfirm: {},
            onCancel: {}
        )
        .frame(width: 600, height: 400)
    }
}

#Preview("Repository root prompt · dark") {
    ThemedPreview(.dark) { _ in RepositoryRootPromptStates() }
}

/// Both reasons to ask, rendered by the preview above and by the snapshot suite (see
/// `ComponentCatalog`) — the folder in the payload never reaches the card, only the case does.
struct RepositoryRootPromptStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            RepositoryRootPromptForm(
                needed: .theRootAbove(URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory))
            )
            RepositoryRootPromptForm(
                needed: .theMainRepository(URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory))
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(theme.colors.sidebarBackground)
    }
}
#endif
