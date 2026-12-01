import Models
import SwiftUI

/// Where a token comes from for a reviewer who is already signed in to the GitHub CLI, as the
/// command to run — clickable, so it goes onto the pasteboard rather than being retyped from a
/// screenshot of a dialog (ADR-012).
///
/// Shown whether or not the button above it is: the button is absent precisely where the app cannot
/// launch `gh` itself, and the sandbox refusing that launch is a machine where the *reviewer*
/// still can. That is the case this row exists for.
struct GitHubCLICommandRow: View {
    var didCopy = false
    var onCopy: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Signed in to the GitHub CLI? This prints a token to paste above:")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.secondaryForeground)
                // A `Form` column sizes by ideal height, which for one line of this is short of
                // the wrapped sentence — and the last line then ends in an ellipsis.
                .fixedSize(horizontal: false, vertical: true)
            CommandRow(command: GitHubCLI.command, didCopy: didCopy, onCopy: onCopy)
        }
    }
}

#if DEBUG
#Preview("GitHub CLI command row") {
    ThemedPreview { _ in
        VStack(alignment: .leading, spacing: 16) {
            GitHubCLICommandRow()
            GitHubCLICommandRow(didCopy: true)
        }
        .padding(16)
        .frame(width: 360)
    }
}
#endif
