import Models
import SwiftUI

/// One row of any chooser group. Explicit colours throughout: the row draws its own selection, and
/// the list's prominent-background styles would turn `.secondary` white on it.
struct ChooserRow: View {
    let content: ChooserRowContent
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .caption) private var ageWidth: CGFloat = 60

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(content.label)
                        .font(theme.fonts.paneTitle)
                        .foregroundStyle(theme.colors.codeForeground)
                        .layoutPriority(1)
                    if let title = content.title {
                        Text(title)
                            .font(theme.fonts.label)
                            .foregroundStyle(theme.colors.codeForeground)
                    }
                }
                .lineLimit(1)
                Text(Self.wording(content.detail))
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    // The interesting end of a path is the right one.
                    .truncationMode(.middle)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let review = content.review {
                ChooserReviewCell(column: review)
            }
            Group {
                if let days = content.ageInDays {
                    // Fixed, so the review column before it lines up from row to row.
                    Text(Self.age(inDays: days))
                        .frame(width: ageWidth, alignment: .trailing)
                } else {
                    // The SDK's relative wording, in the reviewer's own locale — "2 hours ago", "yesterday".
                    Text(content.date, format: .relative(presentation: .named))
                }
            }
            .font(theme.fonts.caption)
            .foregroundStyle(theme.colors.secondaryForeground)
        }
    }

    static func wording(_ detail: ChooserRowDetail) -> String {
        switch detail {
        case let .folder(path):
            return path

        case let .repository(name):
            return name

        case let .reviewRequested(requester?):
            return "Review requested by \(requester)"

        case .reviewRequested(nil):
            return "Review requested"

        case let .pullRequest(state, base):
            return wording(state, base: base)

        case let .reasons(reasons):
            return reasons.map(wording).joined(separator: " · ")
        }
    }

    static func age(inDays days: Int) -> String {
        switch days {
        case 0: return "today"
        case 1: return "yesterday"
        default: return "\(days) days"
        }
    }

    private static func wording(_ reason: ChooserReason) -> String {
        switch reason {
        case .draft: return "Draft"
        case let .conflict(base): return "Conflicts with \(base)"
        case let .checksFailing(check?): return "CI failing: \(check)"
        case .checksFailing(nil): return "CI failing"
        case .checksRunning: return "CI running"
        case let .behind(base): return "Behind \(base)"
        case .autoMerge: return "Auto-merge on"
        case .readyToMerge: return "Ready to merge"
        case let .reviewBy(author): return "Review by \(author)"
        case .noReviewer: return "No reviewer requested"
        case .awaitingReview: return "Awaiting review"
        }
    }

    private static func wording(_ state: PullRequestFacts.State, base: String?) -> String {
        switch (state, base) {
        case let (.open, base?): return "Open into \(base)"
        case (.open, nil): return "Open"
        case let (.draft, base?): return "Draft into \(base)"
        case (.draft, nil): return "Draft"
        case let (.merged, base?): return "Merged into \(base)"
        case (.merged, nil): return "Merged"
        case (.closed, _): return "Closed without merging"
        }
    }
}

#if DEBUG
#Preview("Chooser row") {
    ThemedPreview { _ in
        VStack(spacing: 12) {
            ForEach(RecentReviewContent.demo) { ChooserRow(content: $0.row) }
            ForEach(OwnPullRequestContent.demoYourTurn.prefix(2)) { ChooserRow(content: $0.row) }
        }
        .padding()
        .frame(width: 720)
    }
}
#endif
