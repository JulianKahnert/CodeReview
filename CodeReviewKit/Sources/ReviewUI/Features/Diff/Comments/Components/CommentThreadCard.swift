import Models
import SwiftUI

/// A file's comments, as the popover lists them: the entry under the cursor marked down its leading
/// edge, replies indented under what they answer, and a chip only where a thread has something to
/// admit about itself.
///
/// The card alone, with no presentation around it — which is what buys back the reference image a
/// separate window costs, the way `TokenPromptForm` does for `TokenPromptView` (ADR-013).
struct CommentThreadCard: View {
    let content: CommentContent
    @Environment(\.theme) private var theme

    var body: some View {
        // A popover grows with its content and a remark has no length limit, so without a ceiling a
        // long thread runs off the screen. `fixedSize` is what keeps the ceiling from becoming a
        // floor: a `ScrollView` otherwise takes every point it is offered, which would make even
        // "no comments" 420 tall. Asked for its ideal height instead, it reports the list's, and the
        // frame caps that — so the card is as tall as it needs and scrolls only past the cap.
        ScrollView { list }
            // The card owns this measurement; nothing lines up with it.
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: true)
            .scrollBounceBehavior(.basedOnSize)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            if content.entries.isEmpty, content.pending == nil {
                Text("No comments on this file.")
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                ForEach(content.entries) { entry in
                    row(entry)
                }
            }
            if let pending = content.pending {
                pendingRow(pending)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The comment between `⌘⏎` and the read that brings it back: the words that were typed, at the
    /// secondary colour because they are not on the pull request yet.
    private func pendingRow(_ pending: CommentContent.Pending) -> some View {
        HStack(alignment: .top, spacing: 0) {
            CursorBar(selection: .unselected)
            VStack(alignment: .leading, spacing: 4) {
                if pending.isSending {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Sending…")
                            .font(theme.fonts.caption)
                            .foregroundStyle(theme.colors.secondaryForeground)
                        Spacer(minLength: 0)
                    }
                }
                if let otherPath = pending.otherPath {
                    // Which file the refused words are about: without it a failure over another
                    // file's list reads as if it were that file's.
                    Text("Written on \(otherPath)")
                        .font(theme.fonts.caption)
                        .foregroundStyle(theme.colors.secondaryForeground)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Text(pending.body)
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
                if let suggestion = pending.suggestion {
                    Text(suggestion)
                        .font(theme.fonts.code)
                        .foregroundStyle(theme.colors.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let failure = pending.failure {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(theme.colors.deletedStatus)
                        // Not truncated: the host's own sentence is the only account of why the
                        // comment was refused.
                        Text(failure)
                            .foregroundStyle(theme.colors.codeForeground)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .font(theme.fonts.banner)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ entry: CommentContent.Entry) -> some View {
        HStack(alignment: .top, spacing: 0) {
            CursorBar(selection: entry.selection)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.author)
                        .font(theme.fonts.bannerEmphasized)
                        .foregroundStyle(theme.colors.codeForeground)
                    // Localised for free, and never a formatter of this app's own.
                    Text(entry.createdAt, format: .relative(presentation: .numeric))
                        .font(theme.fonts.caption)
                        .foregroundStyle(theme.colors.secondaryForeground)
                    ForEach(entry.tags, id: \.self) { tag in
                        Chip(chip: tag)
                    }
                    if let chip = entry.chip {
                        Chip(chip: chip)
                    }
                    Spacer(minLength: 0)
                }
                if !entry.body.isEmpty {
                    Text(entry.body)
                        .font(theme.fonts.label)
                        .foregroundStyle(theme.colors.commentBody(for: entry.chip))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let suggestion = entry.suggestion {
                    SuggestionDiff(suggestion: suggestion)
                        .padding(.top, 2)
                }
                if entry.selection == .active, !entry.isReply {
                    affordances(of: entry)
                }
            }
            .padding(.vertical, 6)
            .padding(.trailing, 12)
            // A reply sits under the remark it answers.
            .padding(.leading, entry.isReply ? 8 + theme.metrics.indentPerLevel : 8)
            Spacer(minLength: 0)
        }
        // The cursor bar is a rectangle, which takes whatever height it is offered: without this
        // one entry would divide the whole card between them.
        .fixedSize(horizontal: false, vertical: true)
        .background(theme.colors.selection(for: entry.selection))
        // A settled thread steps back so the ones still to answer are what the eye lands on.
        .opacity(theme.metrics.dimming(isViewed: entry.chip == .resolved || entry.chip == .outdated))
    }

    /// The keys that act on the selected note, under it where the eye already is. Caps and
    /// labels are the hint bar's, so the two cannot disagree (ADR-008).
    @ViewBuilder
    private func affordances(of entry: CommentContent.Entry) -> some View {
        let affordances = Self.affordances(tags: entry.tags, isOutdated: entry.chip == .outdated)
        if !affordances.isEmpty {
            HStack(spacing: 12) {
                ForEach(affordances, id: \.label) { affordance in
                    HStack(spacing: 4) {
                        KeyCap(cap: affordance.cap)
                        Text(affordance.label)
                            .font(theme.fonts.caption)
                            .foregroundStyle(theme.colors.secondaryForeground)
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    private static func affordances(tags: [CommentContent.Chip], isOutdated: Bool) -> [(cap: String, label: String)] {
        let accept = (cap: KeyInput(.return, [.command]).cap, label: "accept")
        let edit = (cap: KeyInput(.i).cap, label: "edit")
        let reject = (cap: KeyInput(.x).cap, label: "reject")
        if tags.contains(.hint) { return [(cap: accept.cap, label: "done")] }
        guard tags.contains(.proposal) else { return [] }
        return isOutdated ? [reject] : [accept, edit, reject]
    }

    /// A suggestion as the change it makes: the rows it replaces over the rows it writes. Where
    /// the old rows are unknown, the new ones stand alone rather than against a guess.
    private struct SuggestionDiff: View {
        let suggestion: CommentContent.Suggestion
        @Environment(\.theme) private var theme

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(heading)
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                ForEach(Array(suggestion.original.enumerated()), id: \.offset) { _, row in
                    line(row, mark: "−", tint: theme.colors.deletedStatus, background: theme.colors.removedLineBackground)
                }
                ForEach(Array(suggestion.replacement.enumerated()), id: \.offset) { _, row in
                    line(row, mark: "+", tint: theme.colors.addedStatus, background: theme.colors.addedLineBackground)
                }
            }
            .background(theme.colors.paneBackground)
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.colors.keycapBackground))
        }

        private var heading: String {
            guard let line = suggestion.line else { return "Suggested change" }
            let last = line + max(suggestion.original.count, 1) - 1
            return last > line ? "Suggested change · lines \(line)–\(last)" : "Suggested change · line \(line)"
        }

        private func line(_ row: String, mark: String, tint: Color, background: Color) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(mark)
                    .foregroundStyle(tint)
                    .frame(width: 20)
                Text(row)
                    .foregroundStyle(theme.colors.codeForeground)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
            }
            .font(theme.fonts.code)
            .padding(.vertical, 1)
            .background(background)
        }
    }

    private struct Chip: View {
        let chip: CommentContent.Chip
        @Environment(\.theme) private var theme

        var body: some View {
            Text(label)
                .font(theme.fonts.caption.weight(.semibold))
                .foregroundStyle(theme.colors.chipForeground(for: chip))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(theme.colors.chipBackground(for: chip), in: .capsule)
        }

        /// What a chip says is a naming decision, so it stays in the view layer; which chip a thread
        /// carries is the state's call.
        private var label: String {
            switch chip {
            case .draft: "Draft"
            case .resolved: "Resolved"
            case .outdated: "Outdated"
            case .proposal: "Proposal"
            case .hint: "Hint"
            case .highPriority: "High"
            case .lowPriority: "Low"
            }
        }
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("States") {
    ThemedPreview { _ in CommentThreadCardStates() }
}

#Preview("States · dark") {
    ThemedPreview(.dark) { _ in CommentThreadCardStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`). Twelve states,
/// because they are the ones the popover has and no screen reference can reach any of them: the
/// system's popover chrome is not this app's pixels, so the card is where they are pinned.
///
/// Every state comes out of a real `CommentsFeature.State` over the demo fixture, so the card cannot
/// show a combination the review is unable to produce.
struct CommentThreadCardStates: View {
    @Environment(\.theme) private var theme

    /// Claude Code's side of the popover: its two kinds of note, one that no longer fits the diff, and
    /// one the reviewer has just accepted.
    private enum Note {
        case proposal
        case hint
        case outdated
        case accepting
    }

    /// What the host refused, in the shape a refusal reaches the list in.
    private enum Answer {
        case sending
        /// A second draft holds the composer, so the words stay in the list.
        case refusedHere
        /// They belong to another file's layer, so this list says which one.
        case refusedElsewhere
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            card(of: Self.commentedPath)
            card(of: "README.md")
            card(of: "App/Resources/onboarding.pdf")
            // The one file of the fixture nobody has commented on.
            card(of: "nothing/here.swift")
            writing(.sending)
            writing(.refusedHere)
            writing(.refusedElsewhere)
            longThread()
            claude(.proposal)
            claude(.hint)
            claude(.outdated)
            claude(.accepting)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.paneBackground)
    }

    private func card(of path: String) -> some View {
        chrome(CommentThreadCard(content: Self.state(of: path).content))
    }

    /// The comment on its way to the host and the two shapes a refusal lands in — the three states a
    /// thread of the fixture cannot produce.
    private func writing(_ answer: Answer) -> some View {
        var state = Self.state(of: "App/Resources/onboarding.pdf")
        state.openDraft(replying: false, seedingHunk: nil, at: 4)
        state.updateBody("Is the licence for this cleared?")
        guard let annotation = state.closeDraft() else {
            return chrome(CommentThreadCard(content: state.content))
        }
        switch answer {
        case .sending:
            state.beginSaving(annotation)

        case .refusedHere:
            // The layer was left and re-opened, so the words have no composer to go back to.
            state.openDraft(replying: false, seedingHunk: nil, at: 5)
            state.rejectSaving(annotation, with: Self.refusal)

        case .refusedElsewhere:
            state.rejectSaving(
                Annotation(path: Self.commentedPath, target: .newThread(line: 4), text: annotation.text),
                with: Self.refusal
            )
        }
        return chrome(CommentThreadCard(content: state.content))
    }

    /// A person's comment with Claude Code's note beside it, in the state `note` names.
    private func claude(_ note: Note) -> some View {
        let path = "Sources/App.swift"
        let proposal = ReviewThread.Proposal(
            audience: note == .hint ? .reviewer : .developer,
            priority: note == .proposal ? .medium : (note == .hint ? .high : .low),
            state: .proposed,
            anchorText: "let retry = cached",
            original: note == .hint ? nil : ["let retry = cached"]
        )
        let claude = ReviewThread(
            id: "proposal-1",
            path: path,
            anchor: .line(4, side: .new),
            isOutdated: note == .outdated,
            comments: [
                ReviewThread.Comment(
                    id: "proposal-1",
                    author: "Claude",
                    body: note == .hint
                        ? "Check that the cache is cleared on sign-out before you approve this."
                        : "Clear the cached task after the await, not before it.\n\n```suggestion\nretry = nil\n```",
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                    proposal: proposal
                )
            ]
        )
        let person = ReviewThread(
            id: "person",
            path: path,
            anchor: .line(2, side: .new),
            comments: [
                ReviewThread.Comment(
                    id: "person-1",
                    author: "reviewer",
                    body: "Why is this read twice?",
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000)
                )
            ]
        )
        var state = CommentsFeature.State(threads: [person, claude], path: path)
        state.select("proposal-1")
        if note == .accepting {
            state.beginSaving(
                Annotation(path: path, target: .newThread(line: 4), text: "Clear the cached task after the await, not before it."),
                proposal: "proposal-1"
            )
        }
        return chrome(CommentThreadCard(content: state.content))
    }

    /// The eighth state, and the only one the fixture cannot hold: a review whose remarks are longer
    /// than the screen. It is what pins the card's ceiling — without it every state fits and the
    /// scroll is invisible to the reference image.
    private func longThread() -> some View {
        let paragraph = """
            The retry here reads the cached task before the await and clears it after, so a late \
            failure evicts whatever a newer caller has since installed and the deduplication \
            silently stops working. It is a race rather than a data race, so neither the compiler \
            nor strict concurrency checking will point at it.
            """
        let threads = (1 ... 8).map { index in
            ReviewThread(
                id: "long-\(index)",
                path: Self.commentedPath,
                anchor: .line(4, side: .new),
                comments: [
                    ReviewThread.Comment(
                        id: "long-comment-\(index)",
                        author: index.isMultiple(of: 2) ? "reviewer" : "author",
                        body: paragraph,
                        createdAt: Date(timeIntervalSince1970: 1_700_000_000)
                    )
                ]
            )
        }
        let state = CommentsFeature.State(threads: threads, path: Self.commentedPath)
        return chrome(CommentThreadCard(content: state.content))
    }

    private static let refusal = ReviewError.commandFailed(
        command: "POST /graphql addPullRequestReviewThread",
        status: 422,
        message: "pull_request_review_thread.line must be part of the diff"
    )

    private func chrome(_ card: CommentThreadCard) -> some View {
        card
            .background(theme.colors.paneBackground, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.colors.keycapBackground))
    }

    private static let commentedPath = "Sources/CodeReviewKit/Clients/GitHubAPI.swift"

    private static func state(of path: String) -> CommentsFeature.State {
        CommentsFeature.State(
            threads: DemoRepository.pullRequest.reviewThreads.filter { $0.path == path },
            path: path
        )
    }
}
#endif
