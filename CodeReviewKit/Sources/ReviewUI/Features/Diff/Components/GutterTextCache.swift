import SwiftUI

/// The gutter's text, resolved once per string instead of once per frame.
///
/// Resolving a `Text` costs about as much again as drawing it, and the gutter reads the same on
/// every frame of a scroll — so the canvas keeps what it resolved and only redraws it (#171).
final class GutterTextCache {
    private var theme: Theme?
    private var numbers: [String: GraphicsContext.ResolvedText] = [:]
    private var markers: [CodeGutter.Marker: GraphicsContext.ResolvedText] = [:]

    /// One row's line numbers, in the code's font and the gutter's tint.
    func numbers(_ text: String, in context: GraphicsContext, of theme: Theme) -> GraphicsContext.ResolvedText {
        invalidate(unless: theme)
        if let held = numbers[text] { return held }
        let resolved = context.resolve(
            Text(text)
                .font(theme.fonts.code)
                .foregroundStyle(theme.colors.gutterForeground)
        )
        numbers[text] = resolved
        return resolved
    }

    /// A commented row's bubble. Interpolated into a `Text` rather than drawn as an `Image`: the
    /// bubble then takes the code's size and its tint the way the numbers do. A resolved one
    /// carries the check and fades back as a viewed line does.
    func marker(_ marker: CodeGutter.Marker, in context: GraphicsContext, of theme: Theme) -> GraphicsContext.ResolvedText {
        invalidate(unless: theme)
        if let held = markers[marker] { return held }
        let resolved = context.resolve(
            Text("\(Image(systemName: CommentCount.symbol(isResolved: marker.isResolved)))")
                .font(theme.fonts.code)
                .foregroundStyle(marker.color.opacity(theme.metrics.dimming(isViewed: marker.isResolved)))
        )
        markers[marker] = resolved
        return resolved
    }

    /// The font and the tint are baked into what was resolved, so a theme change throws it away.
    private func invalidate(unless current: Theme) {
        guard theme != current else { return }
        theme = current
        numbers.removeAll()
        markers.removeAll()
    }
}
