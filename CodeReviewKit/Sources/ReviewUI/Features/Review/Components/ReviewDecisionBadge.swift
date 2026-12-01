import Models
import SwiftUI

/// What the pull request's own verdict reads as, next to the state badge in the toolbar. A bare
/// tinted glyph rather than a word: a toolbar item that resized with its content would shift the
/// window title beside it, which is `ReviewProgress`' rule.
///
/// The reading is carried by the glyph **and** by the label, never by colour alone —
/// `reviewRequired` and "no decision yet" share a tint and differ only in symbol. The words are
/// the card's own (see `InfoOverlay`), because these facts are read on both surfaces and a
/// synonym here would be a second vocabulary to map back.
struct ReviewDecisionBadge: View {
    let content: ReviewDecisionContent
    @Environment(\.theme) private var theme

    var body: some View {
        glyph
            .frame(width: theme.metrics.toolbarGlyph, height: theme.metrics.toolbarGlyph)
            .help(label)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private var glyph: some View {
        switch content {
        case .asking:
            ProgressView()
                .controlSize(.small)

        case let .decided(decision):
            Image(systemName: Self.symbol(for: decision))
                .font(theme.fonts.caption.weight(.semibold))
                .foregroundStyle(theme.colors.decision(for: decision))

        case .unread:
            Image(systemName: "questionmark.circle")
                .font(theme.fonts.caption.weight(.semibold))
                .foregroundStyle(theme.colors.secondaryForeground)
        }
    }

    private static func symbol(for decision: PullRequestFacts.ReviewDecision) -> String {
        switch decision {
        case .approved: "checkmark.seal.fill"
        case .changesRequested: "exclamationmark.triangle.fill"
        case .reviewRequired: "person.crop.circle.badge.exclamationmark.fill"
        case .none: "person.crop.circle"
        }
    }

    private var label: String {
        switch content {
        case .asking:
            return "Asking for the review decision"

        case let .decided(decision):
            switch decision {
            case .approved: return "Approved"
            case .changesRequested: return "Changes requested"
            case .reviewRequired: return "Review required"
            case .none: return "No decision yet"
            }

        case .unread:
            return "The review decision could not be read"
        }
    }
}

#if DEBUG
#Preview("Every reading") {
    ThemedPreview { _ in ReviewDecisionBadgeStates() }
}

#Preview("Every reading · dark") {
    ThemedPreview(.dark) { _ in ReviewDecisionBadgeStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`): the badge in
/// all six readings, which is the only place its glyphs and tints are visible side by side.
struct ReviewDecisionBadgeStates: View {
    @Environment(\.theme) private var theme

    private static let contents: [ReviewDecisionContent] = [
        .asking,
        .decided(.approved),
        .decided(.changesRequested),
        .decided(.reviewRequired),
        .decided(.none),
        .unread
    ]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Self.contents, id: \.self) { content in
                ReviewDecisionBadge(content: content)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.colors.paneBackground)
    }
}
#endif
