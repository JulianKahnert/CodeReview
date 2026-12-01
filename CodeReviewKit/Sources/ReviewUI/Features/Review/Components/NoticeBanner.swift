import SwiftUI

/// What the answer on screen has to admit about itself: a file list the host truncated, a "since
/// your last review" with no baseline to measure from. `UpdateFailureBanner`'s shell — the review
/// below it is real and stays put; this only says what is *not* in it.
struct NoticeBanner: View {
    let content: NoticeContent
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.modifiedStatus)
            Text(content.headline)
                .font(theme.fonts.bannerEmphasized)
                .foregroundStyle(theme.colors.codeForeground)
            Text(content.detail)
                .font(theme.fonts.banner)
                .foregroundStyle(theme.colors.secondaryForeground)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.colors.sidebarBackground)
    }
}

private extension NoticeContent {
    /// What is on screen, said in one line. A naming decision, so it lives here; which of the
    /// three is being said is the state's call.
    var headline: String {
        switch self {
        case let .truncated(shown, total): "Showing \(shown) of \(total) changed files"
        case .incrementalUnavailable, .noReviewYet: "Showing the whole pull request"
        case .commentsUnavailable: "Showing the changes without their comments"
        }
    }

    /// Why. Never a suggestion of what to do about it — there is nothing the reviewer could do.
    var detail: String {
        switch self {
        case .truncated: "GitHub withheld the rest of the list."
        case .incrementalUnavailable: "The commit your last review was left at is gone."
        case .noReviewYet: "You have not reviewed it yet, so there is no baseline to measure from."
        case .commentsUnavailable: "GitHub did not answer with the comment threads."
        }
    }
}

#if DEBUG
#Preview("Every notice") {
    ThemedPreview { _ in NoticeBannerWordings() }
}

#Preview("Every notice · dark") {
    ThemedPreview(.dark) { _ in NoticeBannerWordings() }
}

/// Every wording in one canvas, rendered by the preview above and by the snapshot suite (see
/// `ComponentCatalog`): one banner per case, so a case that arrives without a sentence of its own
/// shows up as a missing line rather than as a blank space in a live window.
struct NoticeBannerWordings: View {
    @Environment(\.theme) private var theme

    private static let notices: [NoticeContent] = [
        .truncated(shown: 300, total: 742),
        .incrementalUnavailable,
        .noReviewYet,
        .commentsUnavailable
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Self.notices, id: \.self) { notice in
                Divider()
                NoticeBanner(content: notice)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.paneBackground)
    }
}
#endif
