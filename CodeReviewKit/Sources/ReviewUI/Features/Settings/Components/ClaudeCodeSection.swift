import Models
import SwiftUI

/// The General pane's Claude Code section: the switch that opens the app's port to it on this Mac, what the port is
/// doing, and the line that adds the app to it, which only the reviewer can run (ADR-014).
struct ClaudeCodeSection: View {
    @Binding var isEnabled: Bool
    var status = MCPServerStatus.off
    var didCopyCommand = false
    var onCopy: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        Section("Claude Code") {
            SettingRow(
                title: "Let Claude Code propose comments",
                help: "CodeReview listens on 127.0.0.1 for Claude Code on this Mac. "
                    + "Nothing it proposes reaches the pull request until you accept it."
            ) {
                Toggle("", isOn: $isEnabled)
                    .labelsHidden()
            }
            statusLine
            SettingRow(help: "Run this once in a terminal to add CodeReview to Claude Code.") {
                EmptyView()
            }
            CommandRow(command: MCPServerControl.commandLine, didCopy: didCopyCommand, onCopy: onCopy)
        }
    }

    /// Laid out whatever the switch says, so turning it on moves nothing below it.
    private var statusLine: some View {
        HStack(spacing: 6) {
            Image(systemName: isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isFailure ? theme.colors.deletedStatus : theme.colors.viewedIndicator)
            Text(statusText)
                .foregroundStyle(theme.colors.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(theme.fonts.label)
        .opacity(isEnabled && status != .off ? 1 : 0)
    }

    private var isFailure: Bool {
        if case .failed = status { return true }
        return false
    }

    private var statusText: String {
        switch status {
        case let .listening(port): "Listening on 127.0.0.1:\(port)"
        case let .failed(reason): reason
        case .off: "Not listening"
        }
    }
}

#if DEBUG
#Preview("Claude Code section") {
    ThemedPreview { _ in
        Form {
            ClaudeCodeSection(isEnabled: .constant(true), status: .listening(port: MCPServerControl.port))
            ClaudeCodeSection(isEnabled: .constant(true), status: .failed(reason: "Port 17234 is in use by another app."))
            ClaudeCodeSection(isEnabled: .constant(false), didCopyCommand: true)
        }
        .formStyle(.grouped)
        .frame(width: 520)
    }
}
#endif
