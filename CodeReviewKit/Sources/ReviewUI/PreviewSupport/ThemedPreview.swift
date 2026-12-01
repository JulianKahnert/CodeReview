#if DEBUG
import SwiftUI

/// A component preview renders without the `AppView` that would inject the theme, so it
/// brings its own — and hands it to `content`, for the background its pane would supply.
struct ThemedPreview<Content: View>: View {
    private let colorScheme: ColorScheme
    private let content: (Theme) -> Content

    init(_ colorScheme: ColorScheme = .light, @ViewBuilder content: @escaping (Theme) -> Content) {
        self.colorScheme = colorScheme
        self.content = content
    }

    var body: some View {
        let theme = Theme.resolved(for: colorScheme)
        return content(theme)
            .environment(\.theme, theme)
            .modifier(ResolvedMotion())
            .environment(\.colorScheme, colorScheme)
            // Pinned so a reference image is the same pixels on every machine: a relative date reads
            // "2 hours ago" here and "vor 2 Stunden" on the developer's own Mac, and only one of the
            // two can be committed. The app itself follows the system, as it must.
            .environment(\.locale, Locale(identifier: "en_US"))
    }
}
#endif
