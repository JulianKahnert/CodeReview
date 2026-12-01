import SwiftUI

/// The Accounts pane's body: the commit identity and the GitHub token share one section group,
/// because both answer "who the app acts as".
struct AccountsSection: View {
    @Binding var authorName: String
    @Binding var authorEmail: String
    var tokenSection = SettingsPane.TokenSection()
    var onTokenChange: (String) -> Void = { _ in }
    var onSaveToken: () -> Void = {}
    var onUseGitHubCLI: () -> Void = {}
    var onCopyCommand: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        Section("GitHub Token") {
            tokenRow
            gitHubCLIRow
            help(
                "A fine-grained token with Pull requests: Read and write, Contents: Read, "
                    + "Metadata: Read. Saving overwrites the stored one; nothing here deletes a "
                    + "credential. A local review needs no token at all."
            )
        }

        Section("Commit Identity") {
            LabeledContent("Name") { TextField("", text: $authorName).frame(width: 220) }
            LabeledContent("Email") { TextField("", text: $authorEmail).frame(width: 220) }
            help(
                "Used only where the gitconfig granted under Git names neither, or none is granted "
                    + "— and only for a commit; nothing else reads them."
            )
        }
    }

    /// The token where the identity above has its name and email: a labelled field, and what is
    /// stored with the button that replaces it on the line below.
    private var tokenRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Never a plain field, and no content type either (ADR-012): a password field is one
            // macOS offers to fill from the Keychain, and no saved password is this token.
            TextField("Token", text: typedToken, prompt: Text("Personal access token"))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(tokenSection.hasStoredToken ? "A token is stored in the Keychain." : "No token stored.")
                    .font(theme.fonts.label)
                Spacer(minLength: 20)
                Button("Save", action: onSaveToken)
                    .disabled(isTokenBlank)
            }
            if let failure = tokenSection.failure {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(theme.colors.deletedStatus)
                    Text(failure)
                        .foregroundStyle(theme.colors.codeForeground)
                    Spacer(minLength: 0)
                }
                .font(theme.fonts.banner)
            }
        }
        .padding(.vertical, 2)
    }

    /// The other way to the same Keychain item, in the shape the grant above uses: the title
    /// left, the button that does it right, and the command to run underneath.
    private var gitHubCLIRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            if tokenSection.canUseGitHubCLI {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("GitHub CLI token")
                    Spacer(minLength: 20)
                    Button("Use GitHub CLI Token", action: onUseGitHubCLI)
                }
            }
            GitHubCLICommandRow(didCopy: tokenSection.didCopyCommand, onCopy: onCopyCommand)
        }
        .padding(.vertical, 2)
    }

    /// The field's two halves, written out for the reason `TokenPromptForm.typedToken` is: a
    /// `Binding` setter carries its own isolation, and the closure written here inherits the
    /// body's actor.
    private var typedToken: Binding<String> {
        Binding(get: { tokenSection.token }, set: { onTokenChange($0) })
    }

    /// Nothing to save: `saveTapped` guards on the trimmed value too, so the button only says so.
    private var isTokenBlank: Bool {
        tokenSection.token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func help(_ text: String) -> some View {
        Text(text)
            .font(theme.fonts.label)
            .foregroundStyle(theme.colors.secondaryForeground)
            .fixedSize(horizontal: false, vertical: true)
    }
}

#if DEBUG
#Preview("Accounts section") {
    ThemedPreview { _ in
        Form {
            AccountsSection(
                authorName: .constant("Demo Reviewer"),
                authorEmail: .constant("demo@example.com"),
                tokenSection: SettingsPane.TokenSection(hasStoredToken: true, canUseGitHubCLI: true)
            )
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}
#endif
