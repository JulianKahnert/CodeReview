import SwiftUI

/// The Git pane's body: the two files of the reviewer's own git setup the app reads, each only
/// once granted, since the machine's git configuration is otherwise shut out (ADR-007).
struct GitSection: View {
    var gitConfigPath: String?
    var chooseGitConfig: () -> Void = {}
    var forgetGitConfig: () -> Void = {}
    var globalIgnorePath: String?
    var chooseGlobalIgnore: () -> Void = {}
    var forgetGlobalIgnore: () -> Void = {}

    var body: some View {
        Section("Config") {
            GrantRow(
                title: "Gitconfig file",
                buttonTitle: "Choose Gitconfig File…",
                path: gitConfigPath,
                help: "Approving a local review commits what was marked viewed. With a gitconfig "
                    + "file granted, its name and email are the commit's — those two keys only, "
                    + "read apart from your machine's own git configuration.",
                choose: chooseGitConfig,
                forget: forgetGitConfig
            )
        }

        Section("Ignore") {
            GrantRow(
                title: "Global ignore file",
                buttonTitle: "Choose Ignore File…",
                path: globalIgnorePath,
                help: "Files ignored by this file or by the repository's .gitignore are left out of the review.",
                choose: chooseGlobalIgnore,
                forget: forgetGlobalIgnore
            )
        }
    }
}

#if DEBUG
#Preview("Git section") {
    ThemedPreview { _ in
        Form {
            GitSection(
                gitConfigPath: "/Users/demo/.gitconfig",
                globalIgnorePath: "/Users/demo/.config/git/ignore"
            )
        }
        .formStyle(.grouped)
        .frame(width: 420)
    }
}
#endif
