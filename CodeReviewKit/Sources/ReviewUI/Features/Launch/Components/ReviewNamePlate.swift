import Models
import SwiftUI

/// How this app writes down a review wherever it has two lines for one: the glyph, the line that
/// names it, and the address under that — the clipboard card's. What each line *says* is
/// `PullRequestNaming`'s; a chooser row is `ChooserRow`, which leads with `repo#n` instead.
struct ReviewNamePlate: View {
    let symbol: String
    let title: String
    /// `nil` where the naming line is already the address, and an empty held line is what that
    /// draws — never the address twice.
    let subtitle: String?
    var isAwaitingTitle = false
    /// What state the pull request is in, where that is known — GitHub's own four colours. `nil` is
    /// every row there is no answer for, and it keeps the neutral glyph it always had.
    var state: PullRequestFacts.State?
    var titleLines = 1
    /// Where the glyph sits against the lines beside it: their middle for a single-line name, their
    /// top where the name is allowed to wrap.
    var glyphAlignment: VerticalAlignment = .center
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: glyphAlignment, spacing: 10) {
            // A fixed column rather than `Label`: the glyphs differ in width, and only a column
            // keeps every name on one edge.
            Image(systemName: symbol)
                .font(theme.fonts.icon)
                .foregroundStyle(tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                // No foreground modifier at all, so a selected row reads `.primary` — white on
                // the selection fill in light mode, which no concrete `Theme` colour can do
                // (issue #56).
                Text(isAwaitingTitle ? "A title on its way" : title)
                    .font(theme.fonts.label)
                    .lineLimit(titleLines, reservesSpace: true)
                    .redacted(reason: isAwaitingTitle ? .placeholder : [])
                // Both lines hold their space whether an answer arrives or not, so nothing
                // resizes when the host answers — or never does.
                Text(subtitle ?? "")
                    .font(theme.fonts.caption)
                    .foregroundStyle(.secondary)
                    // The interesting end of a path is the right one.
                    .truncationMode(.middle)
                    .lineLimit(1, reservesSpace: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// `.secondary` rather than a colour of the palette where the state is unknown: it is what the
    /// glyph has always been, and it is the style that inverts on the selected row (issue #56).
    private var tint: AnyShapeStyle {
        state.map { AnyShapeStyle(theme.colors.state(for: $0)) } ?? AnyShapeStyle(.secondary)
    }
}

#if DEBUG
#Preview("Review name plate") {
    ThemedPreview { _ in ReviewNamePlateStates() }
}

#Preview("Review name plate · dark") {
    ThemedPreview(.dark) { _ in ReviewNamePlateStates() }
}

/// Every shape a name takes: a working tree, a pull request whose title is on its way, one the host
/// answered with, and one it would not answer for at all.
struct ReviewNamePlateStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ReviewNamePlate(symbol: "folder", title: "CodeReview", subtitle: "~/GIT")
            ReviewNamePlate(
                symbol: "arrow.triangle.pull",
                title: "",
                subtitle: "octo/review #41",
                isAwaitingTitle: true
            )
            ReviewNamePlate(
                symbol: "arrow.triangle.pull",
                title: "Widen the context around a change",
                subtitle: "octo/review #41",
                state: .open
            )
            ReviewNamePlate(symbol: "arrow.triangle.pull", title: "octo/review #38", subtitle: nil)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.colors.sidebarBackground)
        // Pinned for the chooser's reason: what a row says must not depend on the locale the
        // reference image happened to be recorded in.
        .environment(\.locale, Locale(identifier: "en_US"))
    }
}
#endif
