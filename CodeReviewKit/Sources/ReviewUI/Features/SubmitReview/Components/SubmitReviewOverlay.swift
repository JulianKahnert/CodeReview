import Models
import SwiftUI

/// The verdict, asked for over the dimmed panes. An overlay and never a sheet, for ADR-013's
/// three reasons — the reference image first among them. Only the box under the verdicts takes
/// focus, and it says so through the state, so the review stands aside while it holds the
/// keyboard and answers every other key this card is asked about.
///
/// The way in and out is the hint bar's, which takes a row for this layer as it does for the
/// others: a card advertising the same three keys would be a second surface saying it (ADR-008).
struct SubmitReviewOverlay: View {
    let content: SubmitPromptContent
    /// The pointer's way out, as the backdrop of the shortcuts overlay is: the card answers to
    /// keys, so the mouse needs a route that is not one. Both it and `onSubmit` name what the
    /// affordance says rather than a press, because the box is a ring inside this layer and no
    /// single key still means either from both sides of it.
    let onCancel: () -> Void
    let onSubmit: () -> Void
    let onChoose: (ReviewVerdict) -> Void
    var onMessageChanged: (String) -> Void = { _ in }
    var onWritingChanged: (Bool) -> Void = { _ in }
    /// The two keys the box routes out, because they are presses and what they *mean* is the
    /// reducer's (ADR-008).
    var onEscape: () -> Void = {}
    var onSave: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            // Filled rather than an opacity modifier, so it also swallows the clicks that would
            // otherwise reach the panes this layer has silenced.
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
                .onTapGesture(perform: onCancel)
            SubmitCard(
                content: content,
                onCancel: onCancel,
                onSubmit: onSubmit,
                onChoose: onChoose,
                onMessageChanged: onMessageChanged,
                onWritingChanged: onWritingChanged,
                onEscape: onEscape,
                onSave: onSave
            )
        }
        .accessibilityAddTraits(.isModal)
    }
}

private struct SubmitCard: View {
    let content: SubmitPromptContent
    let onCancel: () -> Void
    let onSubmit: () -> Void
    let onChoose: (ReviewVerdict) -> Void
    var onMessageChanged: (String) -> Void = { _ in }
    var onWritingChanged: (Bool) -> Void = { _ in }
    var onEscape: () -> Void = {}
    var onSave: () -> Void = {}
    @Environment(\.theme) private var theme
    @FocusState private var isWriting: Bool
    /// A card of the app is typed into, so the box stands aside while one is up rather than
    /// pulling the keyboard back out of it.
    @Environment(\.isUnderACard) private var isUnderACard

    /// Disabled with the box empty where the verdict needs words: the reducer refuses the same
    /// way, but the button saying so first is worth the one extra check.
    private var submitIsDisabled: Bool {
        content.isSubmitting
            || (content.message.isRequired
                && content.message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(content.message.kind == .commitMessage ? "Approve" : "Submit Review")
                    .font(theme.fonts.title)
                    .foregroundStyle(theme.colors.codeForeground)
                Text(
                    content.message.kind == .commitMessage
                        ? "Every viewed hunk is committed, and only what is viewed."
                        : "Your pending comments are sent with the verdict, and so is what you write here."
                )
                .font(theme.fonts.label)
                .foregroundStyle(theme.colors.secondaryForeground)
                // The card is 360 pt wide and this sentence is wider: without it the subtitle
                // truncates rather than wrapping.
                .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(content.choices) { choice in
                    row(choice)
                }
            }
            if let open = openProposalsLine {
                Text(open)
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            messageBox
            if let failure = content.failure {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.colors.deletedStatus)
                    // Not truncated, unlike the banners beside the panes: the host's own sentence
                    // is the only account of why the review was refused.
                    Text(failure)
                        .foregroundStyle(theme.colors.codeForeground)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(theme.fonts.banner)
            }
            HStack(spacing: 8) {
                statusLine
                Spacer(minLength: 0)
                Button("Cancel", action: onCancel)
                    .focusable(false)
                    .disabled(content.isSubmitting)
                Button("Submit", action: onSubmit)
                    .buttonStyle(.borderedProminent)
                    .focusable(false)
                    .disabled(submitIsDisabled)
            }
        }
        // One width for the card, so the highlighted row spans it rather than stopping at the
        // length of the word in it. The card owns this measurement; nothing lines up with it.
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

    /// What Claude Code proposed and the reviewer has not judged, said before submitting clears it.
    private var openProposalsLine: String? {
        var parts: [String] = []
        if content.openProposals > 0 {
            parts.append(content.openProposals == 1 ? "1 proposal" : "\(content.openProposals) proposals")
        }
        if content.openHints > 0 {
            parts.append(content.openHints == 1 ? "1 hint" : "\(content.openHints) hints")
        }
        guard !parts.isEmpty else { return nil }
        return "Still open: \(parts.joined(separator: ", ")). Submitting clears them."
    }

    /// `TextEditor` has no placeholder, so the caption above the box is what names it — the shape
    /// the composer's suggestion block uses.
    private var messageBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(content.message.kind == .commitMessage ? "Commit message" : "Leave a comment")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
            CommentField(
                text: content.message.text,
                font: theme.fonts.label,
                height: CommentField.fiveLines,
                onChange: onMessageChanged
            )
            .focused($isWriting)
        }
        .onAppear { isWriting = content.message.isWriting }
        // The claim retries against the live truth: the review re-claims the keyboard on every
        // loss of its own, and only the flag below tells it to stand aside.
        .onChange(of: isWriting) { _, now in
            if content.message.isWriting, !now {
                // A card of the app took the keyboard: stand aside without reporting it, or the
                // handover the reviewer never made would take the box off.
                if !isUnderACard {
                    isWriting = true
                }
                return
            }
            guard now != content.message.isWriting else { return }
            onWritingChanged(now)
        }
        .onChange(of: content.message.isWriting) { _, now in
            guard isWriting != now else { return }
            isWriting = now
        }
        // The handback for that card: the box takes the keyboard again when it goes, the pair
        // `HunkEditor` holds for the same reason.
        .onChange(of: isUnderACard) { _, isCovered in
            guard content.message.isWriting else { return }
            isWriting = !isCovered
        }
        // On the box's own subtree, never the whole card: neither may fire while the card is
        // merely being chosen from.
        .onExitCommand(perform: onEscape)
        .background {
            // ⌘⏎ rides the key-equivalent path, which a text surface never eats — the hidden
            // button below is what catches it.
            Button("", action: onSave)
                .keyboardShortcut(.return, modifiers: .command)
                .opacity(0)
                .allowsHitTesting(false)
                .focusable(false)
        }
    }

    private func row(_ choice: SubmitPromptContent.Choice) -> some View {
        Button { onChoose(choice.verdict) } label: {
            HStack(spacing: 0) {
                CursorBar(selection: choice.selection, isFlush: true)
                HStack(spacing: 6) {
                    Image(systemName: choice.verdict.symbol)
                        .foregroundStyle(theme.colors.verdict(for: choice.verdict))
                        .frame(width: 16)
                    Text(choice.verdict.label)
                        .foregroundStyle(theme.colors.codeForeground)
                    Spacer(minLength: 0)
                }
                .font(theme.fonts.label)
                .padding(.leading, 8)
                .padding(.trailing, 6)
            }
            // Definite, not a minimum: the bar is a rectangle, so an open-ended row would divide
            // the card between the three, and one pinned to its ideal would stop short of the ends.
            .frame(height: theme.metrics.sidebarRowHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The review owns one focusable surface: a row that could take the keyboard would
        // answer the next key itself (`ReviewView`'s `.focusable`).
        .focusable(false)
        // Clipped to the fill's own shape, so the cursor bar's square corners follow the
        // rounded selection instead of standing out over it.
        .clipShape(.rect(cornerRadius: theme.metrics.selectionCornerRadius))
        .background(
            theme.colors.selection(for: choice.selection),
            in: .rect(cornerRadius: theme.metrics.selectionCornerRadius)
        )
    }

    /// Laid out in every state, so a verdict going out moves nothing beside it — the rule
    /// `FileHeader` follows for its copy-confirmation glyph (ADR-003).
    private var statusLine: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("Submitting…")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
        }
        .opacity(content.isSubmitting ? 1 : 0)
        .animation(.default, value: content.isSubmitting)
    }
}

private extension ReviewVerdict {
    /// GitHub's own three words, because the reviewer is submitting to GitHub and a synonym here
    /// would be a second vocabulary to map back.
    var label: String {
        switch self {
        case .approve: "Approve"
        case .requestChanges: "Request changes"
        case .comment: "Comment"
        }
    }

    /// The row's leading glyph — a naming decision in the view layer exactly as the word above.
    var symbol: String {
        switch self {
        case .approve: "checkmark.circle"
        case .requestChanges: "exclamationmark.circle"
        case .comment: "bubble.left"
        }
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("Over the review") {
    PreviewCatalog.screen(.pullRequest, submit: .choosing).view
}

#Preview("Over the review · dark") {
    PreviewCatalog.screen(.pullRequest, .dark, submit: .choosing).view
}

#Preview("Refused") {
    PreviewCatalog.screen(.pullRequest, submit: .refused).view
}

#Preview("States") {
    ThemedPreview { _ in SubmitCardStates() }
}

#Preview("States · dark") {
    ThemedPreview(.dark) { _ in SubmitCardStates() }
}

/// Rendered by the preview above and by the snapshot suite (see `ComponentCatalog`).
struct SubmitCardStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SubmitCard(content: Self.choosing, onCancel: {}, onSubmit: {}, onChoose: { _ in })
            SubmitCard(content: Self.commented, onCancel: {}, onSubmit: {}, onChoose: { _ in })
            SubmitCard(content: Self.submitting, onCancel: {}, onSubmit: {}, onChoose: { _ in })
            SubmitCard(content: Self.refused, onCancel: {}, onSubmit: {}, onChoose: { _ in })
            SubmitCard(content: Self.workingTree, onCancel: {}, onSubmit: {}, onChoose: { _ in })
            SubmitCard(content: Self.withOpenProposals, onCancel: {}, onSubmit: {}, onChoose: { _ in })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(24)
        .background(theme.colors.paneBackground)
    }

    private static let choosing = card(.pullRequest)

    /// The verdict GitHub refuses wordless, with the words that let it out — and the state the box
    /// holds the keyboard in (issue #122).
    private static let commented = card(
        .pullRequest,
        choice: .comment,
        message: "The retry evicts a task it no longer owns; see the catch below.",
        writing: true
    )

    /// The one place the in-flight state exists as a reference image: no catalogued screen holds
    /// still on it, because it is the moment a real submission answers before the next frame.
    private static let submitting = card(.pullRequest, submitting: true)

    private static let refused = card(.pullRequest, refusal: "Can not approve your own pull request")

    /// A working tree offers one verdict and words its commit where the pull request's second and
    /// third rows are (ADR-009).
    private static let workingTree = card(.mixedChanges, message: "Fix the flaky retry")

    /// What Claude Code left unjudged, named before submitting clears it.
    private static let withOpenProposals = card(.pullRequest, openProposals: 2, openHints: 1)

    /// A real state's answer, so the card cannot render a state the reducer is unable to produce —
    /// the shape `CommentComposerStates` uses.
    private static func card(
        _ repository: DemoRepository,
        choice: ReviewVerdict = .approve,
        message: String = "",
        writing: Bool = false,
        submitting: Bool = false,
        refusal: String? = nil,
        openProposals: Int = 0,
        openHints: Int = 0
    ) -> SubmitPromptContent {
        var state = SubmitReviewFeature.State(
            review: repository.ref,
            choice: choice,
            openProposals: openProposals,
            openHints: openHints
        )
        state.message = message
        state.setWriting(writing)
        if submitting {
            _ = state.beginSubmit()
        }
        if let refusal {
            state.rejectSubmit(with: ReviewError.commandFailed(
                command: "POST /graphql submitPullRequestReview",
                status: 200,
                message: refusal
            ))
        }
        return state.overlayContent
    }
}
#endif
