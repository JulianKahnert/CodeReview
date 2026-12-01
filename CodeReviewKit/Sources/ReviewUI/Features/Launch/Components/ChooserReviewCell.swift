import Models
import SwiftUI

/// A *Your Turn* or *Waiting* row's review column: the human review, and in red under it the
/// unresolved comments. Its width is fixed, so the column lines up from row to row.
struct ChooserReviewCell: View {
    let column: ChooserReviewColumn
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 132

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(Self.wording(column.verdict), systemImage: Self.symbol(column.verdict))
                .foregroundStyle(theme.colors.review(for: column.verdict))
            if column.unresolvedThreads > 0 {
                Text(Self.unresolved(column.unresolvedThreads))
                    .foregroundStyle(theme.colors.pullRequestClosed)
            }
        }
        .font(theme.fonts.caption.weight(.medium))
        .lineLimit(1)
        .frame(width: width, alignment: .leading)
    }

    static func wording(_ verdict: HumanReview.Verdict?) -> String {
        switch verdict {
        case .changesRequested: return "Changes requested"
        case .approved: return "Approved"
        case .commented: return "Commented"
        case nil: return "No review"
        }
    }

    static func unresolved(_ count: Int) -> String {
        count == 1 ? "1 unresolved comment" : "\(count) unresolved comments"
    }

    private static func symbol(_ verdict: HumanReview.Verdict?) -> String {
        switch verdict {
        case .changesRequested: return "exclamationmark.circle.fill"
        case .approved: return "checkmark.circle.fill"
        case .commented: return "bubble.left.fill"
        case nil: return "circle.dashed"
        }
    }
}

#if DEBUG
#Preview("Review column") {
    ThemedPreview { _ in
        VStack(alignment: .leading, spacing: 12) {
            ChooserReviewCell(column: ChooserReviewColumn(verdict: .changesRequested, unresolvedThreads: 2))
            ChooserReviewCell(column: ChooserReviewColumn(verdict: .approved, unresolvedThreads: 1))
            ChooserReviewCell(column: ChooserReviewColumn(verdict: .commented, unresolvedThreads: 0))
            ChooserReviewCell(column: ChooserReviewColumn(verdict: nil, unresolvedThreads: 0))
        }
        .padding()
    }
}
#endif
