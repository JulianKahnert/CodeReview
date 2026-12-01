import SwiftUI

/// The General pane's support row — the address in full, and clicking it composes a mail to it.
struct SupportSection: View {
    var onSupportRequested: () -> Void = {}

    var body: some View {
        Section("Support") {
            SettingRow(
                title: "Questions and bug reports",
                help: "Writes to the app's author, with \"CodeReview Support\" as the subject."
            ) {
                Button(SupportContact.address, action: onSupportRequested)
                    .buttonStyle(.link)
            }
        }
    }
}

#if DEBUG
#Preview("Support section") {
    ThemedPreview { _ in
        Form { SupportSection() }
            .formStyle(.grouped)
            .frame(width: 420)
    }
}
#endif
