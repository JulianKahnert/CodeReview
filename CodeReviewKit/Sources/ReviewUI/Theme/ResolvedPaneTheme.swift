import SwiftUI

/// Sizes the file list and the diff pane; nothing outside them reads `\.reviewTextSize`,
/// so nothing outside them is affected by it.
struct ResolvedPaneTheme: ViewModifier {
    @Environment(\.reviewTextSize) private var reviewTextSize
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.environment(\.theme, .resolved(for: colorScheme, textSize: reviewTextSize))
    }
}
