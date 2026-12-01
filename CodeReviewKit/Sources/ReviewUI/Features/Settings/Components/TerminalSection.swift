import Models
import SwiftUI

/// The General pane's terminal section — the alias line CodeReview ▸ Copy Terminal Command… also
/// hands over, reachable here with no review window in front (*Open reviews from the terminal*).
struct TerminalSection: View {
    var didCopyCommand = false
    var onCopy: () -> Void = {}

    var body: some View {
        Section("Terminal") {
            SettingRow(
                title: "Open reviews from the terminal",
                help: "The line goes into `~/.zshrc`; every new terminal then opens the current "
                    + "repository with `codereview .`"
            ) {
                EmptyView()
            }
            CommandRow(command: TerminalCommand.alias, didCopy: didCopyCommand, onCopy: onCopy)
        }
    }
}

#if DEBUG
#Preview("Terminal section") {
    ThemedPreview { _ in
        Form { TerminalSection() }
            .formStyle(.grouped)
            .frame(width: 420)
    }
}
#endif
