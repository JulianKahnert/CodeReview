import SwiftUI

/// The Appearance pane's body. "Motion" stays the group header: animations are motion in
/// Apple's language.
struct AppearanceSection: View {
    @Binding var showsAnimations: Bool
    @Binding var reviewTextSize: ReviewTextSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Section("Motion") {
            SettingRow(
                title: "Show animations",
                help: "The checkmark draws itself on as a mark lands, a marked hunk folds "
                    + "instead of vanishing, and the pane glides to the next one. Turn it off "
                    + "and all of it happens instantly. macOS's own Reduce Motion turns it off "
                    + "for you."
            ) {
                Toggle("", isOn: animations)
                    .labelsHidden()
                    .disabled(reduceMotion)
            }
        }
        Section("Text") {
            SettingRow(
                title: "Text size",
                help: "Sizes the file list and the diff: the tree, the path, hunk headers, the "
                    + "code with its line numbers, comments and the editor. The toolbar, the "
                    + "hint bar and Settings keep their size."
            ) {
                Picker("", selection: $reviewTextSize) {
                    ForEach(ReviewTextSize.allCases, id: \.self) { size in
                        Text(label(for: size)).tag(size)
                    }
                }
                .labelsHidden()
            }
        }
    }

    /// Displayed off while macOS reduces motion, which an app cannot override — written through a
    /// constant so the reviewer's own choice survives in `UserDefaults` and comes back with it.
    private var animations: Binding<Bool> {
        guard reduceMotion else { return $showsAnimations }
        return .constant(false)
    }

    private func label(for size: ReviewTextSize) -> String {
        switch size {
        case .small: "Small"
        case .standard: "Default"
        case .large: "Large"
        case .larger: "Larger"
        }
    }
}

#if DEBUG
#Preview("Appearance section") {
    ThemedPreview { _ in
        Form { AppearanceSection(showsAnimations: .constant(true), reviewTextSize: .constant(.standard)) }
            .formStyle(.grouped)
            .frame(width: 420)
    }
}
#endif
