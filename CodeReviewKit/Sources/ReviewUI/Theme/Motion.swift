import ComposableArchitecture
import SwiftUI

extension EnvironmentValues {
    /// Whether the app's motion plays at all — the checkmark drawing itself on, a hunk folding on a
    /// curve, the pane gliding to the next one. Written once, at the root of a hierarchy, exactly
    /// as ``theme`` is.
    @Entry var animatesMotion = true
}

/// Writes ``EnvironmentValues/animatesMotion`` from the reviewer's own switch and macOS's Reduce
/// Motion, so no leaf view combines the two.
struct ResolvedMotion: ViewModifier {
    @Shared(.appStorage(SettingsFeature.showAnimationsKey)) private var showsAnimations = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.environment(\.animatesMotion, showsAnimations && !reduceMotion)
    }
}
