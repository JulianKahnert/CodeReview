import Models
import SwiftUI

/// The pull request's own facts, over the dimmed columns, arranged the way GitHub's own page is:
/// the title and where it wants to land, then the box of facts that decide whether it can, then
/// the description. An overlay and never a sheet, for ADR-013's reasons — the reference image
/// first among them.
///
/// Every row is drawn whether or not the host had an answer for it: a fact this app could not read
/// is stated as unread, never left out, because a missing row and a fact that is simply quiet look
/// identical to a reviewer (ADR-006).
struct InfoOverlay: View {
    let content: PullRequestInfoContent
    /// The address, clicked — the card's own way to the pull request itself.
    let onOpenAddress: () -> Void
    /// The pointer's way out, as the other two cards have: this one answers to keys, so the mouse
    /// needs a route that is not one.
    let onClose: () -> Void
    @Environment(\.theme) private var theme
    /// Where the description is scrolled to — the view's own state, which is why the reducer counts
    /// presses instead of holding an offset (ADR-008).
    @State private var scroll = DiffScroll()

    private static let cardWidth: CGFloat = 620
    private static let descriptionHeight: CGFloat = 240

    var body: some View {
        ZStack {
            // Filled rather than an opacity modifier, so it also swallows the clicks that would
            // otherwise reach the columns this layer has silenced.
            Rectangle()
                .fill(theme.colors.overlayBackdrop)
                .onTapGesture(perform: onClose)
            card
        }
        .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
                .padding(20)
            Divider()
            facts
                .padding(20)
            Divider()
            description
                .padding(20)
        }
        .frame(width: Self.cardWidth, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .shadow(radius: 20, y: 6)
    }

    // MARK: - Heading

    private var heading: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(content.facts.title)
                    .font(theme.fonts.title)
                    .foregroundStyle(theme.colors.codeForeground)
                    .fixedSize(horizontal: false, vertical: true)
                address
            }
            HStack(spacing: 8) {
                statePill
                Text("\(content.facts.author.isEmpty ? "Unknown author" : content.facts.author) wants to merge")
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
                branchChip(content.facts.headBranch)
                Text("into")
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
                branchChip(content.facts.baseBranch)
            }
            labels
        }
    }

    /// The card's own way to the pull request itself, kept looking exactly like the plain text it
    /// replaces — the link pointer on hover is the only sign that it is a control.
    private var address: some View {
        Button(action: onOpenAddress) {
            Text(content.address)
                .font(theme.fonts.label)
                .foregroundStyle(theme.colors.secondaryForeground)
        }
        .buttonStyle(.plain)
        // The review owns one focusable surface; a second one would take the keys this card
        // answers to (as `HelpOverlay`'s does).
        .focusable(false)
        .pointerStyle(.link)
        .help("Open the pull request on github.com")
    }

    @ViewBuilder
    private var labels: some View {
        if content.facts.labels.isEmpty {
            Text("No labels")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(content.facts.labels, id: \.name) { Self.labelChip($0, theme: theme) }
                }
            }
            .scrollIndicators(.hidden)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(content.facts.labels.map(\.name).joined(separator: ", "))
        }
    }

    /// Border and text in the label's own colour, on a transparent fill — GitHub's own dark-mode
    /// treatment, legible in both appearances without a per-label black/white luminance rule.
    ///
    /// Static and `fileprivate` rather than an instance method: the component catalogue's
    /// `PullRequestLabelStates` renders the same chip with no card of its own to read `theme` from.
    fileprivate static func labelChip(_ label: PullRequestFacts.Label, theme: Theme) -> some View {
        Text(label.name)
            .font(theme.fonts.caption)
            .foregroundStyle(theme.colors.label(hex: label.color))
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay {
                Capsule().strokeBorder(theme.colors.label(hex: label.color).opacity(0.55), lineWidth: 1)
            }
    }

    private var statePill: some View {
        HStack(spacing: 4) {
            Image(systemName: "arrow.trianglehead.pull")
            Text(content.facts.state.label)
        }
        .font(theme.fonts.caption.weight(.semibold))
        .foregroundStyle(theme.colors.paneBackground)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(theme.colors.state(for: content.facts.state), in: .capsule)
    }

    /// Truncated in the middle: a branch name is told apart by both of its ends, and this app's
    /// own names carry the issue at the front and the subject at the back.
    ///
    /// Nothing caps it here. The row is what has the width, and a `Text` in it hugs its name until
    /// the row runs out — a fixed cap plus `fixedSize()` measured the name untruncated instead.
    private func branchChip(_ name: String) -> some View {
        Text(name)
            .font(theme.fonts.keycap)
            .foregroundStyle(theme.colors.focus)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(theme.colors.focus.opacity(0.12), in: .rect(cornerRadius: 5))
    }

    // MARK: - The box of facts

    private var facts: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusRow(checks)
            statusRow(review)
            statusRow(merge)
            statusRow(conflicts)
            statusRow(autoMerge)
        }
    }

    private func statusRow(_ fact: Fact) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: fact.symbol)
                .font(theme.fonts.label)
                .foregroundStyle(fact.tint)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(fact.verdict)
                    .font(theme.fonts.label.weight(.semibold))
                    .foregroundStyle(theme.colors.codeForeground)
                Text(fact.detail)
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
            }
        }
    }

    @ViewBuilder
    private var description: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Description")
                .font(theme.fonts.caption.weight(.semibold))
                .foregroundStyle(theme.colors.secondaryForeground)
                .textCase(.uppercase)
            if content.description.characters.isEmpty {
                Text("No description provided.")
                    .font(theme.fonts.label)
                    .foregroundStyle(theme.colors.secondaryForeground)
            } else {
                body(of: content.description)
            }
        }
    }

    private func body(of description: AttributedString) -> some View {
        ScrollView {
            Text(description)
                .font(theme.fonts.message)
                .foregroundStyle(theme.colors.codeForeground)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Capped, then sized to what is in it: a two-line description must not leave the card
        // holding a page of empty space, and a long one has to stop somewhere.
        .frame(maxHeight: Self.descriptionHeight)
        .fixedSize(horizontal: false, vertical: true)
        .scrollBounceBehavior(.basedOnSize)
        .scrollPosition($scroll.position)
        .onScrollGeometryChange(for: DiffScroll.Metrics.self) {
            DiffScroll.Metrics(
                offset: $0.contentOffset.y,
                page: $0.containerSize.height,
                content: $0.contentSize.height
            )
        } action: { _, metrics in
            scroll.observe(metrics)
        }
        // Deliberately without `initial:`: the count outlives the card, so a card reopened
        // after a scroll has to start at the top rather than where the last one was left.
        .onChange(of: content.scrollSteps) { was, now in
            scroll.halfPages(now - was)
        }
    }

    // MARK: - What the rows say

    /// One row of the box: the glyph carries the state, the tint finds it, and the two lines say
    /// it in GitHub's own wording — these facts are read on its page too, and a synonym here
    /// would be a second vocabulary to map back.
    private struct Fact {
        let symbol: String
        let tint: Color
        let verdict: String
        let detail: String
    }

    /// What a signal the host would not answer reads as. Never "none": the two are different
    /// things to tell a reviewer, and only one of them is about the pull request (ADR-006).
    private func unread(_ what: String) -> Fact {
        Fact(
            symbol: "questionmark.circle",
            tint: theme.colors.secondaryForeground,
            verdict: "\(what) could not be read",
            detail: "The host did not answer this one"
        )
    }

    private var review: Fact {
        guard let signals = content.facts.signals else { return unread("The review decision") }
        let tint = theme.colors.decision(for: signals.reviewDecision)
        func decided(_ symbol: String, _ verdict: String, _ detail: String) -> Fact {
            Fact(symbol: symbol, tint: tint, verdict: verdict, detail: detail)
        }
        switch signals.reviewDecision {
        case .approved:
            return decided("checkmark.seal.fill", "Approved", "A reviewer has signed this off")

        case .changesRequested:
            return decided("exclamationmark.triangle.fill", "Changes requested", "A reviewer has asked for changes")

        case .reviewRequired:
            return decided(
                "person.crop.circle.badge.exclamationmark.fill",
                "Review required",
                "At least one approving review is required"
            )

        case .none:
            return decided("person.crop.circle", "No decision yet", "Nobody has been asked and nobody has answered")
        }
    }

    private var checks: Fact {
        guard let signals = content.facts.signals else { return unread("The checks") }
        let tint = theme.colors.checks(for: signals.checks)
        func checked(_ symbol: String, _ verdict: String, _ detail: String) -> Fact {
            Fact(symbol: symbol, tint: tint, verdict: verdict, detail: detail)
        }
        switch signals.checks {
        case .passing:
            return checked("checkmark.circle.fill", "All checks have passed", "The host reported no failing check")

        case .failing:
            return checked("xmark.circle.fill", "Some checks have failed", "The pull request cannot land until they pass")

        case .pending:
            return checked("clock.fill", "Checks are running", "The host has not finished them yet")

        case .none:
            return checked("circle.dashed", "No checks", "This pull request has none to run")
        }
    }

    private var merge: Fact {
        guard let signals = content.facts.signals else { return unread("The merge state") }
        let tint = theme.colors.mergeState(for: signals.mergeState)
        func merging(_ verdict: String, _ detail: String) -> Fact {
            Fact(symbol: "arrow.triangle.merge", tint: tint, verdict: verdict, detail: detail)
        }
        switch signals.mergeState {
        case .clean: return merging("Ready to merge", "Merging can be performed automatically")
        case .blocked: return merging("Blocked", "A rule on the base branch is holding it")
        case .behind: return merging("Behind the base branch", "The branch has to be updated first")
        case .dirty: return merging("Conflicting", "The branch and its base disagree")
        case .unstable: return merging("Checks not passing", "Merging is possible, but not cleanly")
        case .draft: return merging("Draft", "A draft cannot be merged")
        case .unknown: return merging("Merge state unknown", "The host has not worked it out yet")
        }
    }

    private var conflicts: Fact {
        let tint = theme.colors.conflicts(content.facts.hasConflicts)
        func conflicting(_ symbol: String, _ verdict: String, _ detail: String) -> Fact {
            Fact(symbol: symbol, tint: tint, verdict: verdict, detail: detail)
        }
        switch content.facts.hasConflicts {
        case true:
            return conflicting(
                "exclamationmark.triangle.fill",
                "Conflicts with the base branch",
                "They have to be resolved before merging"
            )

        case false:
            return conflicting("checkmark.circle.fill", "No conflicts with the base branch", "The branch and its base agree")

        case nil:
            return conflicting("clock.fill", "Conflicts not yet computed", "GitHub is still working it out")
        }
    }

    private var autoMerge: Fact {
        let tint = theme.colors.secondaryForeground
        guard let autoMerge = content.facts.autoMerge else {
            return Fact(
                symbol: "bolt.slash.fill",
                tint: tint,
                verdict: "Auto-merge is off",
                detail: "The pull request merges only by hand"
            )
        }
        return Fact(
            symbol: "bolt.fill",
            tint: tint,
            verdict: "Auto-merge is on",
            detail: "It lands by \(autoMerge.method.label) as soon as the rules allow"
        )
    }
}

/// GitHub's own word for each state, in the view layer where every user-facing string belongs.
/// One copy, read by the card's pill and by the badge that opens the card.
extension PullRequestFacts.State {
    var label: String {
        switch self {
        case .draft: "Draft"
        case .open: "Open"
        case .merged: "Merged"
        case .closed: "Closed"
        }
    }
}

private extension PullRequestFacts.AutoMerge.Method {
    var label: String {
        switch self {
        case .merge: "merge commit"
        case .squash: "squash"
        case .rebase: "rebase"
        }
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("Over the review") {
    PreviewCatalog.screen(.pullRequest, info: true).view
}

#Preview("Over the review · dark") {
    PreviewCatalog.screen(.pullRequest, .dark, info: true).view
}

#Preview("Labels") {
    ThemedPreview { _ in PullRequestLabelStates() }
}

#Preview("Labels · dark") {
    ThemedPreview(.dark) { _ in PullRequestLabelStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`): the chip in
/// the shapes the clamp and the fallback have to prove — three ordinary labels, enough of them to
/// run past the row's width, one name long enough on its own, white and black pulled into the
/// appearance's band, a malformed hex, and the empty state.
struct PullRequestLabelStates: View {
    @Environment(\.theme) private var theme

    private static let rows: [[PullRequestFacts.Label]] = [
        [
            PullRequestFacts.Label(name: "bug", color: "d73a4a"),
            PullRequestFacts.Label(name: "enhancement", color: "a2eeef"),
            PullRequestFacts.Label(name: "needs-tests", color: "0b1e3d")
        ],
        (1...8).map { PullRequestFacts.Label(name: "label-\($0)", color: "8250df") },
        [
            PullRequestFacts.Label(
                name: "a label name so long that its chip alone runs past the width the row has",
                color: "8250df"
            )
        ],
        [PullRequestFacts.Label(name: "near-white", color: "ffffff")],
        [PullRequestFacts.Label(name: "near-black", color: "000000")],
        [PullRequestFacts.Label(name: "malformed", color: "nope")]
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(Self.rows.enumerated()), id: \.offset) { _, labels in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(labels, id: \.name) { InfoOverlay.labelChip($0, theme: theme) }
                    }
                }
                .scrollIndicators(.hidden)
            }
            Text("No labels")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(theme.colors.paneBackground)
    }
}
#endif
