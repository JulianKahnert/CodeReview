import Models
import SwiftUI

/// The offer made when the app comes forward with a pull request address copied (*Open a pull
/// request*) — a card in the window's own hierarchy, never an alert or a sheet (ADR-013).
struct PullRequestSuggestionCard: View {
    let content: PullRequestSuggestionContent
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @Environment(\.theme) private var theme
    /// The window behind the card, so confirming can let the keyboard go first.
    @State private var window: NSWindow?

    var body: some View {
        ZStack {
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
            PullRequestSuggestionForm(content: content, onConfirm: confirm, onCancel: onCancel)
        }
        .accessibilityAddTraits(.isModal)
        .background(WindowReader(window: $window))
    }

    /// Opening tears down whatever holds the window's first responder — the chooser's list,
    /// usually — and a holder torn down unresigned leaves the review's claim nowhere: letting
    /// go only works *before* the open action is sent. Cancel keeps its hands off,
    /// because what is under the card goes on holding the keyboard.
    private func confirm() {
        window?.makeFirstResponder(nil)
        onConfirm()
    }
}

/// The card on its own, so a component snapshot can render its states without a backdrop behind
/// each one (see `ComponentCatalog`).
struct PullRequestSuggestionForm: View {
    let content: PullRequestSuggestionContent
    var onConfirm: () -> Void = {}
    var onCancel: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Open this pull request?")
                .font(theme.fonts.title)
                .foregroundStyle(theme.colors.codeForeground)
            // Two lines held whether the title arrives or not.
            ReviewNamePlate(
                symbol: "arrow.triangle.pull",
                title: naming.title,
                subtitle: naming.subtitle,
                isAwaitingTitle: naming.isAwaitingTitle,
                state: content.state,
                titleLines: 2,
                glyphAlignment: .top
            )
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.quaternary, lineWidth: 1)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                // `Esc` and `↩` reach these as key equivalents, which are consulted ahead of the
                // responder chain — so the review behind keeps neither key silenced.
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .focusable(false)
                Button("Review", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .focusable(false)
            }
        }
        .frame(width: 360, alignment: .leading)
        .padding(24)
        .background {
            // The shadow sits on the card's own silhouette, not the modifier chain above: cast
            // from the VStack it would pick up the opaque buttons inside and smudge the material.
            RoundedRectangle(cornerRadius: 16)
                .fill(.regularMaterial)
                .shadow(radius: 20, y: 6)
        }
    }

    /// The two lines the plate draws — title else address, address never repeated — resolved
    /// from the content's raw fields the same way every other surface names a pull request.
    private var naming: PullRequestNaming {
        PullRequestNaming(title: content.title, address: content.address, isAwaitingTitle: content.isAwaitingTitle)
    }
}

#if DEBUG
#Preview("Pull request suggestion") {
    ThemedPreview { _ in
        PullRequestSuggestionCard(content: .demo(title: nil), onConfirm: {}, onCancel: {})
            .frame(width: 600, height: 400)
    }
}

#Preview("Pull request suggestion · dark") {
    ThemedPreview(.dark) { _ in PullRequestSuggestionStates() }
}

/// The address alone, and the two shapes a host's answer gives it — rendered by the preview
/// above and by the snapshot suite (see `ComponentCatalog`).
struct PullRequestSuggestionStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            // The first frame of every offer: the title as a redacted placeholder.
            PullRequestSuggestionForm(content: .demo(title: nil, isAwaitingTitle: true))
            PullRequestSuggestionForm(content: .demo(title: nil))
            PullRequestSuggestionForm(content: .demo(title: "Widen the context around a change", state: .open))
            PullRequestSuggestionForm(
                content: .demo(address: "octo/review #38", title: "Colour the diff by syntax", state: .merged)
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
        .background(theme.colors.sidebarBackground)
    }
}

extension PullRequestSuggestionContent {
    /// One offer, named by the same rule the app names every pull request by.
    static func demo(
        address: String = "octo/review #41",
        title: String?,
        state: PullRequestFacts.State? = nil,
        isAwaitingTitle: Bool = false
    ) -> Self {
        Self(address: address, title: title, state: state, isAwaitingTitle: isAwaitingTitle)
    }
}
#endif
