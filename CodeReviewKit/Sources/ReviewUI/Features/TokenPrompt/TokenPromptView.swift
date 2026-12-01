import ComposableArchitecture
import Models
import SwiftUI

/// The form over the dimmed app. The backdrop is the shortcuts overlay's, so the two layers this
/// app puts over its content read as one language. An overlay rather than a sheet, for ADR-013's
/// reason: a sheet is a window of its own, which the snapshot strategy cannot capture.
struct TokenPromptView: View {
    @Bindable var store: StoreOf<TokenPromptFeature>
    /// Whether the prompt is still the one the app has up. Asked before what the field writes is
    /// forwarded: `Esc` aborts the edit, and AppKit's revert lands after the card is gone — this
    /// store cannot tell that write from a keystroke, and the reducer it belongs to no longer has
    /// state to take it.
    let isStillUp: () -> Bool
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
            TokenPromptForm(
                token: store.token,
                failure: store.failure,
                canUseGitHubCLI: store.canUseGitHubCLI,
                didCopyCommand: store.didCopyCommand,
                onTokenChange: { typed in
                    guard isStillUp() else { return }
                    store.send(.tokenChanged(typed))
                },
                onSave: { store.send(.saveTapped) },
                onUseGitHubCLI: { store.send(.gitHubCLITokenRequested) },
                onCopyCommand: { store.send(.commandCopied) },
                onCancel: { store.send(.cancelTapped) }
            )
        }
        .accessibilityAddTraits(.isModal)
    }
}

/// The card on its own, so a component snapshot can render its states without three backdrops
/// stacked behind them (see `ComponentCatalog`).
struct TokenPromptForm: View {
    let token: String
    let failure: String?
    /// Whether a usable `gh` was found on this machine (ADR-012). Absent, the card is the plain
    /// paste prompt — a button that could only fail is worse than no button.
    var canUseGitHubCLI = false
    /// Whether the command has just been copied, so the row can acknowledge it (ADR-012).
    var didCopyCommand = false
    var onTokenChange: (String) -> Void = { _ in }
    var onSave: () -> Void = {}
    var onUseGitHubCLI: () -> Void = {}
    var onCopyCommand: () -> Void = {}
    var onCancel: () -> Void = {}
    @Environment(\.theme) private var theme
    /// Claimed as the card appears: the prompt exists to be typed into, and the review behind it
    /// holds the keyboard until something takes it.
    @FocusState private var isFieldFocused: Bool

    /// The field's two halves, written out because a `Binding` setter carries its own isolation:
    /// handing the stored closure over directly converts a non-isolated function value into one,
    /// and the closure written here inherits the body's main actor instead.
    private var typedToken: Binding<String> {
        Binding(get: { token }, set: { onTokenChange($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("GitHub token")
                    .font(theme.fonts.title)
                    .foregroundStyle(theme.colors.codeForeground)
                // The permissions are named because a token minted without them fails on the
                // first call, and the reviewer would have no way to know which one was missing
                // (ADR-012).
                Text("A fine-grained token with Pull requests: Read and write, Contents: Read, Metadata: Read.")
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
            }
            if canUseGitHubCLI {
                // Above the field, because a machine with `gh` already holds a credential and
                // minting a second one by hand is the longer way round (ADR-012).
                Button("Use GitHub CLI Token", action: onUseGitHubCLI)
                    .buttonStyle(.borderedProminent)
                orPasteDivider
            }
            // Never a plain field: a pasted credential must not sit on screen in the clear, and
            // it is never logged either (ADR-012).
            SecureField("Personal access token", text: typedToken)
                .textFieldStyle(.roundedBorder)
                .font(theme.fonts.code)
                .frame(width: 320)
                .focused($isFieldFocused)
                .onAppear { isFieldFocused = true }
                // Return saves, rather than a default button on the window: a keyboard shortcut
                // here would take `↩` from the review behind it (ADR-008's rule).
                .onSubmit(onSave)
            commandToRun
            if let failure {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.colors.deletedStatus)
                    Text(failure)
                        .foregroundStyle(theme.colors.codeForeground)
                    Spacer(minLength: 0)
                }
                .font(theme.fonts.banner)
                .frame(width: 320, alignment: .leading)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // `Esc` closes it, the way the pull-request door's card is closed: the prompt now
                // opens over a review, whose own `Esc` would otherwise unwind the pane behind it
                // while this card stays up.
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: onSave)
                    .disabled(token.isEmpty)
            }
            .frame(width: 320)
        }
        .padding(24)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .shadow(radius: 20, y: 6)
    }

    /// Where a token comes from for a reviewer who is already signed in to the GitHub CLI, as the
    /// command to run — clickable, so it goes onto the pasteboard rather than being retyped from a
    /// screenshot of a dialog (ADR-012).
    ///
    /// Shown whether or not the button above is: the button is absent precisely where the app cannot
    /// launch `gh` itself, and the sandbox refusing that launch is a machine where the *reviewer*
    /// still can. That is the case this row exists for.
    private var commandToRun: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Signed in to the GitHub CLI? This prints a token to paste above:")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
            CommandRow(command: GitHubCLI.command, didCopy: didCopyCommand, onCopy: onCopyCommand)
        }
        .frame(width: 320, alignment: .leading)
    }

    /// Says that the field below is the other way, not the next step.
    private var orPasteDivider: some View {
        HStack(spacing: 8) {
            rule
            Text("or paste a token")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
            rule
        }
        .frame(width: 320)
    }

    private var rule: some View {
        Rectangle()
            .fill(theme.colors.keycapBackground)
            .frame(height: 1)
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("Token prompt") {
    ThemedPreview { _ in
        TokenPromptView(
            store: Store(
                initialState: {
                    var state = TokenPromptFeature.State(pullRequest: DemoRepository.pullRequestURL)
                    state.canUseGitHubCLI = true
                    return state
                }()
            ) {
                TokenPromptFeature()
            },
            isStillUp: { true }
        )
        .frame(width: 600, height: 460)
    }
}

#Preview("Token prompt · dark") {
    ThemedPreview(.dark) { _ in TokenPromptStates() }
}

/// The empty form, the one a machine with `gh` gets, and one the Keychain refused — rendered by
/// the preview above and by the snapshot suite (see `ComponentCatalog`).
struct TokenPromptStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            TokenPromptForm(token: "", failure: nil)
            TokenPromptForm(token: "", failure: nil, canUseGitHubCLI: true)
            // The command row acknowledging the copy — the one state its checkmark appears in.
            TokenPromptForm(token: "", failure: nil, didCopyCommand: true)
            TokenPromptForm(
                token: "github_pat_11ABCDEF",
                failure: "`keychain save` failed with status -25308: User interaction is not allowed."
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(theme.colors.sidebarBackground)
    }
}
#endif
