import SwiftUI

/// The General pane's guided-tour section — no row title, since the section header already says
/// "Guided Tour" and a row repeating it would say the same word twice.
struct GuidedTourSection: View {
    var onTourReplayRequested: () -> Void = {}

    var body: some View {
        Section("Guided Tour") {
            SettingRow(
                title: nil,
                help: "The first review walks you through the three modes. This starts that "
                    + "walk-through over."
            ) {
                Button("Show the Tour Again", action: onTourReplayRequested)
            }
        }
    }
}

#if DEBUG
#Preview("Guided tour section") {
    ThemedPreview { _ in
        Form { GuidedTourSection() }
            .formStyle(.grouped)
            .frame(width: 420)
    }
}
#endif
