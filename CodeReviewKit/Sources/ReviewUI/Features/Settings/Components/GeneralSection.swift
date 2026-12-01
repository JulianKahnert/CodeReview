import SwiftUI

/// The General pane's first section — a `Section` only, so the parent `Form` decides the style and
/// the catalogue can put every section into one (`ComponentCatalog`).
struct GeneralSection: View {
    @Binding var watchesClipboard: Bool

    var body: some View {
        Section("Starting Points") {
            SettingRow(
                title: "Watch the clipboard for pull requests",
                help: "When CodeReview comes forward, offer to open a pull request address you "
                    + "have copied. macOS asks before the app may read the clipboard."
            ) {
                Toggle("", isOn: $watchesClipboard)
                    .labelsHidden()
            }
        }
    }
}

#if DEBUG
#Preview("General section") {
    ThemedPreview { _ in
        Form { GeneralSection(watchesClipboard: .constant(true)) }
            .formStyle(.grouped)
            .frame(width: 420)
    }
}
#endif
