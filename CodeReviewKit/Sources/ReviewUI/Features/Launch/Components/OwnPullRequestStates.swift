#if DEBUG
import Models
import SwiftUI

/// *Your Turn*, *Waiting* and *Recent* as the chooser draws them with a token behind it, outside the
/// `List` for `ReviewRequestStates`' reason: the snapshot strategy renders no table content.
struct OwnPullRequestStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ChooserGroupHeader(title: "Your Turn", isFirst: true)
            // The review requests after the reviewer's own rows, so the review column is seen to line up.
            card(OwnPullRequestContent.demoYourTurn.map { ($0.id.absoluteString, $0.row) } + DatedReviewRequest.demo.map { ($0.row.label, $0.row) })
            ChooserGroupHeader(title: "Waiting")
            card(OwnPullRequestContent.demoWaiting.map { ($0.id.absoluteString, $0.row) })
            ChooserGroupHeader(title: "Recent")
            // Hours only: "3 days ago" moves to "4 days ago" across a clock change, and the reference with it.
            card(RecentReviewContent.demo.prefix(2).map { ($0.id, $0.row) })
            ChooserLegend()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.colors.sidebarBackground)
        // Pinned for `ReviewRequestStates`' reason: a recent row dates itself in the reviewer's locale.
        .environment(\.locale, Locale(identifier: "en_US"))
    }

    private func card(_ rows: [(id: String, row: ChooserRowContent)]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.id) { id, row in
                ChooserRow(content: row)
                    .chooserCardSegment(row.bar, at: ChooserCardPosition(of: id, in: rows.map(\.id)))
            }
        }
    }
}

extension OwnPullRequestContent {
    /// Every reason and every review a row can give, in *Your Turn*'s order, through the same
    /// resolution the live answer goes through.
    static let demoYourTurn: [Self] = [
        demo("swift-tools", 5, "Cache the parsed rules", days: 3, review: .init(.changesRequested, by: "tom"), unresolvedThreads: 2),
        demo(
            "codereview",
            42,
            "Fold unchanged context",
            days: 4,
            base: "develop",
            hasConflicts: true,
            isBehindBase: true,
            review: .init(.approved, by: "lena")
        ),
        demo("home-automation", 30, "Log the boiler state", days: 1, review: .init(.approved, by: "tom")),
        demo("pdf-archiver", 19, "Rename the export folder", days: 0, review: .init(.commented, by: "mia"), unresolvedThreads: 1),
        demo("swift-tools", 11, "Speed up the formatter", days: 1, hasRequestedReviewer: false),
        demo("swift-tools", 8, "Add a lint rule for force unwraps", days: 2, isDraft: true, checks: .failing(check: "RuleTests"))
    ].compactMap(\.self)

    static let demoWaiting: [Self] = [
        demo("pdf-archiver", 17, "Read the document date from the scan", days: 0),
        demo(
            "home-automation",
            23,
            "Turn the heating down at night",
            days: 12,
            checks: .running,
            autoMerge: true,
            review: .init(.approved, by: "tom")
        )
    ].compactMap(\.self)

    private static func demo(
        _ repository: String,
        _ number: Int,
        _ title: String,
        days: Int,
        base: String = "main",
        isDraft: Bool = false,
        hasConflicts: Bool = false,
        isBehindBase: Bool = false,
        checks: OwnPullRequest.Checks = .passing,
        hasRequestedReviewer: Bool = true,
        autoMerge: Bool = false,
        review: HumanReview? = nil,
        unresolvedThreads: Int = 0
    ) -> Self? {
        PullRequestLocator(owner: "JulianKahnert", repository: repository, number: number).map {
            DatedOwnPullRequest(
                pullRequest: OwnPullRequest(
                    url: $0.webURL,
                    title: title,
                    updated: .distantPast,
                    isDraft: isDraft,
                    base: base,
                    hasConflicts: hasConflicts,
                    isBehindBase: isBehindBase,
                    checks: checks,
                    hasRequestedReviewer: hasRequestedReviewer,
                    autoMerge: autoMerge,
                    review: review,
                    unresolvedThreads: unresolvedThreads
                ),
                ageInDays: days
            ).content
        }
    }
}

#Preview("Own pull requests") {
    ThemedPreview { _ in OwnPullRequestStates() }
}

#Preview("Own pull requests · dark") {
    ThemedPreview(.dark) { _ in OwnPullRequestStates() }
}
#endif
