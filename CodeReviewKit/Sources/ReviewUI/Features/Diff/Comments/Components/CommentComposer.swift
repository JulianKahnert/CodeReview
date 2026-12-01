import Models
import SwiftUI

/// Where a comment is written: the prose, and — where the reviewer opened it with `i` — the hunk's
/// lines under it, ready to become a suggestion GitHub can apply.
///
/// The card alone, so it has a reference image of its own. Pure SwiftUI, and with no key
/// wiring of its own: the card is a window of its own, and both keys that leave it are answered by
/// the review's single handler — measured by hand, because a synthesized press proves nothing here.
/// ⌘Z is the editor's own undo (ADR-010).
struct CommentComposer: View {
    let content: CommentContent.Draft
    let onBodyChange: (String) -> Void
    let onSuggestionChange: (String) -> Void
    @Environment(\.theme) private var theme
    @Environment(\.isUnderACard) private var isUnderACard
    /// Which box has the keyboard, held for both of them: a claim that could not see its sibling
    /// would pull the keyboard out of the suggestion block on the next keystroke.
    @FocusState private var focus: Field?
    /// The box the keyboard was last in, so a claim put back after a loss goes where the reviewer
    /// was typing rather than to the top of the card.
    @State private var lastFocused = Field.prose

    private enum Field: Hashable {
        case prose
        case suggestion
    }

    /// Twelve lines of code, as a viewport rather than a limit: the block is exactly this tall
    /// whatever is in it, and the text scrolls inside it rather than pushing the popover off the
    /// screen.
    private static let suggestionHeight: CGFloat = 190

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(content.kind.heading)
                .font(theme.fonts.bannerEmphasized)
                .foregroundStyle(theme.colors.codeForeground)
            CommentField(
                text: content.body,
                font: theme.fonts.label,
                height: CommentField.fiveLines,
                onChange: onBodyChange
            )
            .focused($focus, equals: .prose)
            // The composer's row id is the draft's serial, so `id` is what makes SwiftUI build a
            // fresh box per draft instead of carrying one across (ADR-010).
            .id("\(content.serial)-prose")
            if let suggestion = content.suggestion {
                Text("Suggestion")
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
                CommentField(
                    text: suggestion,
                    font: theme.fonts.code,
                    height: Self.suggestionHeight,
                    onChange: onSuggestionChange
                )
                .focused($focus, equals: .suggestion)
                .id("\(content.serial)-code")
            }
            if let failure = content.failure {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.colors.deletedStatus)
                    // Not truncated: the host's own sentence is the only account of why the comment
                    // was refused.
                    Text(failure)
                        .foregroundStyle(theme.colors.codeForeground)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(theme.fonts.banner)
            }
            affordances
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A fresh draft opens on the prose box, and the claim retries against the live truth —
        // but only while *neither* box holds the keyboard, or typing in the suggestion block would
        // be pulled back to the prose one keystroke by keystroke.
        .onAppear { focus = .prose }
        // The claim retries against the live truth, exactly as `HunkEditor`'s does — but not
        // while a card of the app is up, or it would fight the card for a keyboard neither
        // box is entitled to right now.
        .onChange(of: focus) { _, now in
            guard let now else {
                guard !isUnderACard else { return }
                focus = lastFocused
                return
            }
            lastFocused = now
        }
    }

    /// The caps come from the `KeyInput`s themselves, so a cap and the key it advertises cannot
    /// disagree (ADR-008's rule, one layer in).
    private var affordances: some View {
        HStack(spacing: 10) {
            Text("Nothing is published until you submit the review.")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
            Spacer(minLength: 0)
            // Beneath the box and against its trailing edge, where the eye lands after reading
            // what was typed.
            ForEach(Self.affordances, id: \.label) { affordance in
                HStack(spacing: 4) {
                    KeyCap(cap: affordance.cap)
                    Text(affordance.label)
                        .font(theme.fonts.caption)
                        .foregroundStyle(theme.colors.secondaryForeground)
                }
            }
        }
    }

    private static let affordances: [(cap: String, label: String)] = [
        (cap: KeyInput(.return, [.command]).cap, label: "save"),
        (cap: KeyInput(.escape).cap, label: "discard")
    ]
}

private extension CommentContent.Draft.Kind {
    /// What the card is headed. A user-facing string, so it stays in the view layer — which of the
    /// three it is, is the state's call.
    var heading: String {
        switch self {
        case .newThread: return "New comment"
        case .reply: return "Reply"
        case .wholeFile: return "Comment on the file"
        }
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("States") {
    ThemedPreview { _ in CommentComposerStates() }
}

#Preview("States · dark") {
    ThemedPreview(.dark) { _ in CommentComposerStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`): a comment
/// carrying the hunk's lines, a reply carrying prose alone, and a refusal — the three states the
/// composer has, none of which a screen reference can reach.
struct CommentComposerStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            composer(replying: false, body: "Rename this so the call site reads as an answer.")
            composer(replying: true, body: "Still true after the rename.")
            composer(
                replying: false,
                body: "This line is outside the host's own diff.",
                failure: "pull_request_review_thread.line must be part of the diff"
            )
            composer(replying: false, body: Self.manyLines)
            // `i` or `t` from a file row: prose alone, headed for the file rather than a line.
            composer(replying: false, body: "This file is doing two jobs.", anchoringToTheFile: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.paneBackground)
    }

    /// A real state's answer, so the composer cannot render a draft the layer is unable to produce.
    private func composer(
        replying: Bool,
        body: String,
        failure: String? = nil,
        anchoringToTheFile: Bool = false
    ) -> some View {
        var state = CommentsFeature.State(
            threads: DemoRepository.pullRequest.reviewThreads.filter { $0.path == Self.path },
            path: Self.path
        )
        state.openDraft(replying: replying, seedingHunk: Self.hunk, at: anchoringToTheFile ? nil : 4)
        state.updateBody(body)
        // Through the whole write, so the refusal lands the way it does in the app: on a composer
        // the commit has already closed.
        if let failure, let annotation = state.closeDraft() {
            state.beginSaving(annotation)
            state.rejectSaving(
                annotation,
                with: ReviewError.commandFailed(
                    command: "POST /graphql addPullRequestReviewThread",
                    status: 422,
                    message: failure
                )
            )
        }
        return CommentComposer(
            content: state.content.draft ?? CommentContent.Draft(kind: .newThread, body: body, suggestion: nil, serial: 0),
            onBodyChange: { _ in },
            onSuggestionChange: { _ in }
        )
        .background(theme.colors.paneBackground, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.colors.keycapBackground))
    }

    /// Both ways a comment outgrows two lines — wrapped prose and typed returns — because the height
    /// is measured through the text container and only wrapping depends on its width.
    private static let manyLines = """
        This one runs past the two lines the composer used to clip at, so the reference image is \
        what catches a field that stops growing with its text.

        A second paragraph, after a blank line.
        And a third, short.
        """

    private static let path = "Sources/CodeReviewKit/Clients/GitHubAPI.swift"

    /// The fixture's own hunk, so the seeded lines are the ones the diff shows.
    private static var hunk: DiffHunk? {
        guard case let .text(hunks) = DemoRepository.pullRequest.changedFiles
            .first(where: { $0.path == path })?.diff
        else { return nil }
        return hunks.first
    }
}
#endif
