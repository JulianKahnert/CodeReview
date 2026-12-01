import SwiftUI

/// The ⇧⌘O dialog over the dimmed app (*Open a pull request*). The backdrop is the token prompt's,
/// which is the shortcuts overlay's, so every layer this app puts over its content reads as one
/// language — and an overlay rather than a sheet for ADR-013's reason: a sheet is a window of its
/// own, which the snapshot strategy cannot capture.
struct OpenPullRequestPromptView: View {
    let input: String
    let isUnaddressed: Bool
    let canConfirm: Bool
    let onInputChange: (String) -> Void
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
            OpenPullRequestForm(
                input: input,
                isUnaddressed: isUnaddressed,
                canConfirm: canConfirm,
                onInputChange: onInputChange,
                onConfirm: onConfirm,
                onCancel: onCancel
            )
        }
        .accessibilityAddTraits(.isModal)
    }
}

/// The card on its own, so a component snapshot can render its states without a backdrop behind
/// each one (see `ComponentCatalog`).
struct OpenPullRequestForm: View {
    let input: String
    /// Something has been typed and it addresses no pull request. Resolved by the state, because
    /// whether a string is an address is a fact worth a unit test rather than a rendered pixel.
    let isUnaddressed: Bool
    let canConfirm: Bool
    var onInputChange: (String) -> Void = { _ in }
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}
    @Environment(\.theme) private var theme
    /// Claimed as the card appears: the dialog exists to be typed into, and the review behind it
    /// holds the keyboard until something takes it.
    @FocusState private var isFieldFocused: Bool

    /// The field's two halves, written out because a `Binding` setter carries its own isolation —
    /// the same reason `TokenPromptForm` writes them out.
    private var typedInput: Binding<String> {
        Binding(get: { input }, set: { onInputChange($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Open Pull Request")
                    .font(theme.fonts.title)
                    .foregroundStyle(theme.colors.codeForeground)
                // The second form is named here rather than in the placeholder, which has room
                // for one of them and would truncate the other.
                Text("Its address, or owner/name#123.")
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
            }
            TextField("https://github.com/owner/name/pull/123", text: typedInput)
                .textFieldStyle(.roundedBorder)
                .font(theme.fonts.code)
                .frame(width: 360)
                .focused($isFieldFocused)
                .onAppear { isFieldFocused = true }
                // Return confirms. A `.defaultAction` button would bind `↩` for as long as this
                // card is on screen, and the review behind it is the app's other claim on that key.
                .onSubmit(onConfirm)
            if isUnaddressed {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.colors.deletedStatus)
                    Text("That is not a pull request address.")
                        .foregroundStyle(theme.colors.codeForeground)
                    Spacer(minLength: 0)
                }
                .font(theme.fonts.banner)
                .frame(width: 360, alignment: .leading)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // `Esc` closes it. This is app-dialog territory rather than the review's keymap,
                // and while this card is up there is no review key left to take
                // (ADR-008).
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Review", action: onConfirm)
                    .disabled(!canConfirm)
            }
            .frame(width: 360)
        }
        .padding(24)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .shadow(radius: 20, y: 6)
    }
}

#if DEBUG
#Preview("Open pull request") {
    ThemedPreview { _ in
        OpenPullRequestPromptView(
            input: "",
            isUnaddressed: false,
            canConfirm: false,
            onInputChange: { _ in },
            onConfirm: {},
            onCancel: {}
        )
        .frame(width: 600, height: 400)
    }
}

#Preview("Open pull request · dark") {
    ThemedPreview(.dark) { _ in OpenPullRequestStates() }
}

/// The empty field, one that addresses a review, and one that addresses nothing — rendered by the
/// preview above and by the snapshot suite (see `ComponentCatalog`).
struct OpenPullRequestStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            OpenPullRequestForm(input: "", isUnaddressed: false, canConfirm: false)
            OpenPullRequestForm(input: "octo/review#41", isUnaddressed: false, canConfirm: true)
            OpenPullRequestForm(input: "octo/review 41", isUnaddressed: true, canConfirm: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(theme.colors.sidebarBackground)
    }
}
#endif
