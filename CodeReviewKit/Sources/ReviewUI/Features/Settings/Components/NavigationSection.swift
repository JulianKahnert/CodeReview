import SwiftUI

/// The Navigation pane's body: where the cursor goes next after a mark.
struct NavigationSection: View {
    @Binding var movesOnAfterMarking: Bool

    var body: some View {
        Section("Marking") {
            SettingRow(
                title: "Move on after marking",
                help: "Space marks what is under the cursor and then steps to the next one — "
                    + "the next file, hunk or line, depending on the mode. Taking a mark back "
                    + "never moves you."
            ) {
                Toggle("", isOn: $movesOnAfterMarking)
                    .labelsHidden()
            }
        }
    }
}

#if DEBUG
#Preview("Navigation section") {
    ThemedPreview { _ in
        Form { NavigationSection(movesOnAfterMarking: .constant(true)) }
            .formStyle(.grouped)
            .frame(width: 420)
    }
}
#endif
