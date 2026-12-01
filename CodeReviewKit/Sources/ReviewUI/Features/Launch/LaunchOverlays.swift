import ComposableArchitecture
import SwiftUI

/// The app's four cards, chained rather than stacked as separate overlays so more than one can
/// never be on screen at once. The menu stays live while a card is up, so the one the reviewer
/// just asked for comes first — a ⇧⌘O that put its dialog behind the token prompt would read as a
/// menu item that does nothing. Cancelling it uncovers whatever it was over.
struct LaunchOverlays: View {
    @Bindable var store: StoreOf<LaunchFeature>

    var body: some View {
        if let prompt = store.openPrompt {
            OpenPullRequestPromptView(
                input: prompt.input,
                isUnaddressed: prompt.isUnaddressed,
                canConfirm: prompt.canConfirm,
                onInputChange: { store.send(.openInputChanged($0)) },
                onConfirm: { store.send(.openConfirmed) },
                onCancel: { store.send(.openDismissed) }
            )
        } else if let tokenPromptStore = store.scope(state: \.tokenPrompt, action: \.tokenPrompt) {
            // A pull request was asked for and there is no token to open it with. An overlay
            // rather than a sheet, for ADR-013's reasons — a sheet is a window of its own,
            // which the snapshot strategy cannot capture.
            TokenPromptView(store: tokenPromptStore, isStillUp: { store.tokenPrompt != nil })
        } else if let prompt = store.rootPrompt {
            // A repository was chosen that the review cannot open on alone, and a second panel
            // is about to ask for the folder it is missing (issue #48 §4). Ahead of the terminal
            // card for the chain's own reason: ⌘O's card must not cover a dialog the reviewer
            // asked for afterwards, and cancelling that one uncovers this again.
            RepositoryRootPromptView(
                needed: prompt.needed,
                onConfirm: { store.send(.repositoryRootConfirmed) },
                onCancel: { store.send(.repositoryRootDeclined) }
            )
        } else if let prompt = store.terminalPrompt {
            // Last in the chain, and safe to be: CopyTerminalCommand disables itself while
            // `hasCardUp` is already true (KeyboardShortcutsCommand's own precedent for a menu
            // item that must not queue an ask behind a card already up), so this branch is never
            // reached with one of the other three waiting behind it.
            TerminalCommandCard(
                didCopyCommand: prompt.didCopyCommand,
                onCopy: { store.send(.terminalCommandCopied) },
                onDone: { store.send(.terminalCommandDismissed) }
            )
        } else if let suggestion = store.suggestion {
            // Last in the chain, and safe there: the reducer refuses to seat this while any of
            // the four above it is up, the same guarantee `TerminalCommandCard` relies on.
            PullRequestSuggestionCard(
                content: suggestion.content,
                onConfirm: { store.send(.suggestionConfirmed) },
                onCancel: { store.send(.suggestionDismissed) }
            )
        }
    }
}

extension EnvironmentValues {
    /// Whether one of the cards above is over this view. Read by the review, which claims the
    /// keyboard back on every loss and would take it straight off a card's field.
    @Entry var isUnderACard = false
}

#if DEBUG
#Preview("Open pull request over the chooser") {
    var state = LaunchFeature.State()
    state.openPrompt = LaunchFeature.OpenPullRequestPrompt()
    return ThemedPreview { _ in
        LaunchOverlays(store: Store(initialState: state) { LaunchFeature() })
            .frame(width: 600, height: 400)
    }
}
#endif
