import AppKit
import ComposableArchitecture
import Models
import SwiftUI

/// The app's preferences window, opened with ⌘, (*Menu bar*): a sidebar over six grouped
/// sections (#156), the shape Xcode's own Settings uses once a single pane has outgrown a `Form`.
public struct SettingsView: View {
    @State private var store = Store(initialState: SettingsFeature.State()) { SettingsFeature() }
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    /// Written out rather than bound through the state: a shared value is mutated under its own
    /// lock, and the switch is state the launch side reads (`SettingsFeature`).
    private var watchesClipboard: Binding<Bool> {
        Binding(get: { store.watchesClipboard }, set: { store.send(.watchesClipboardChanged($0)) })
    }

    /// The same shape, for the switch the review side reads.
    private var movesOnAfterMarking: Binding<Bool> {
        Binding(get: { store.movesOnAfterMarking }, set: { store.send(.movesOnAfterMarkingChanged($0)) })
    }

    /// And again, for the switch every root reads before it lets anything move.
    private var showsAnimations: Binding<Bool> {
        Binding(get: { store.showsAnimations }, set: { store.send(.showAnimationsChanged($0)) })
    }

    /// The same shape, for the picker `AppView` sizes the code under review from.
    private var reviewTextSize: Binding<ReviewTextSize> {
        Binding(get: { store.reviewTextSize }, set: { store.send(.reviewTextSizeChanged($0)) })
    }

    /// The persisted raw string, mapped from the sidebar's selection through the reducer so the
    /// window reopens on the section it was left on.
    private var selectedSectionID: Binding<String> {
        Binding(
            get: { store.selectedSectionID },
            set: { store.send(.sectionSelected(SettingsSection(persisted: $0))) }
        )
    }

    /// The same shape, for the switch that opens the app's port to Claude Code.
    private var claudeCodeServerEnabled: Binding<Bool> {
        Binding(get: { store.claudeCodeServerEnabled }, set: { store.send(.claudeCodeServerToggled($0)) })
    }

    private var authorName: Binding<String> {
        Binding(get: { store.authorName }, set: { store.send(.authorNameChanged($0)) })
    }

    private var authorEmail: Binding<String> {
        Binding(get: { store.authorEmail }, set: { store.send(.authorEmailChanged($0)) })
    }

    public var body: some View {
        SettingsPane(
            watchesClipboard: watchesClipboard,
            movesOnAfterMarking: movesOnAfterMarking,
            showsAnimations: showsAnimations,
            reviewTextSize: reviewTextSize,
            selectedSectionID: selectedSectionID,
            derivedDataPath: store.derivedDataLabel,
            globalIgnorePath: store.globalIgnoreLabel,
            gitConfigPath: store.gitConfigLabel,
            authorName: authorName,
            authorEmail: authorEmail,
            tokenSection: SettingsPane.TokenSection(
                hasStoredToken: store.hasStoredToken,
                token: store.tokenEntry.token,
                failure: store.tokenEntry.failure,
                canUseGitHubCLI: store.tokenEntry.canUseGitHubCLI,
                didCopyCommand: store.tokenEntry.didCopyCommand
            ),
            chooseDerivedData: chooseDerivedData,
            forgetDerivedData: { store.send(.derivedDataForgotten) },
            chooseGlobalIgnore: chooseGlobalIgnore,
            forgetGlobalIgnore: { store.send(.globalIgnoreForgotten) },
            chooseGitConfig: chooseGitConfig,
            forgetGitConfig: { store.send(.gitConfigForgotten) },
            onTourReplayRequested: { store.send(.tourReplayRequested) },
            didCopyTerminalCommand: store.didCopyTerminalCommand,
            onCopyTerminalCommand: { store.send(.terminalCommandCopied) },
            claudeCodeServerEnabled: claudeCodeServerEnabled,
            claudeCodeServerStatus: store.serverStatus,
            didCopyClaudeCodeCommand: store.didCopyClaudeCodeCommand,
            onCopyClaudeCodeCommand: { store.send(.claudeCodeCommandCopied) },
            onSupportRequested: { store.send(.supportRequested) },
            onTokenChange: { store.send(.tokenEntry(.tokenChanged($0))) },
            onSaveToken: { store.send(.tokenEntry(.saveTapped)) },
            onUseGitHubCLI: { store.send(.tokenEntry(.gitHubCLITokenRequested)) },
            onCopyCommand: { store.send(.tokenEntry(.commandCopied)) }
        )
        // The app's third root, and the rule is that each root writes the theme once.
        .environment(\.theme, .resolved(for: colorScheme))
        // The label the grant addresses isn't `@Shared` — it needs a dependency to resolve —
        // so it is read fresh whenever the pane opens.
        .task { store.send(.onAppear) }
    }

    /// Run here for ADR-011's division of labour: storing the grant is the reducer's, running
    /// the panel is the shell's — and this scene's only shell is this view.
    @MainActor
    private func chooseDerivedData() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Grant"
        panel.message = "Choose Xcode's DerivedData folder — usually under ~/Library/Developer/Xcode. "
            + "Granting it lets the app read which workspace uses a repository."
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        store.send(.derivedDataChosen(folder))
    }

    /// The same division as ``chooseDerivedData``, over a file rather than a folder: both
    /// `~/.gitconfig` and `~/.config/git/config` are choosable from the home directory it opens
    /// at, since which one holds the identity is the reviewer's own machine's business.
    @MainActor
    private func chooseGitConfig() {
        let panel = NSOpenPanel()
        panel.directoryURL = .homeDirectory
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Grant"
        panel.message = "Choose the gitconfig file that names you — usually ~/.gitconfig. "
            + "Granting it lets a commit carry your name and email."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        store.send(.gitConfigChosen(file))
    }

    /// The same file panel, opened where git looks when `core.excludesFile` is unset.
    @MainActor
    private func chooseGlobalIgnore() {
        let panel = NSOpenPanel()
        let xdgFolder = URL.homeDirectory.appending(path: ".config/git", directoryHint: .isDirectory)
        panel.directoryURL = FileManager.default.fileExists(atPath: xdgFolder.path) ? xdgFolder : .homeDirectory
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Grant"
        panel.message = "Choose your global git ignore file, e.g. ~/.gitignore or ~/.config/git/ignore."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        store.send(.globalIgnoreChosen(file))
    }
}

/// The pane on its own, so a component snapshot can render the switches both ways — one process has
/// one `UserDefaults`, so two stores could never disagree about them (see `ComponentCatalog`).
struct SettingsPane: View {
    @Binding var watchesClipboard: Bool
    @Binding var movesOnAfterMarking: Bool
    @Binding var showsAnimations: Bool
    @Binding var reviewTextSize: ReviewTextSize
    /// The persisted raw string; `selection` below maps it onto `SettingsSection` and falls back
    /// to `.general` when it does not decode.
    @Binding var selectedSectionID: String
    var derivedDataPath: String?
    var globalIgnorePath: String?
    var gitConfigPath: String?
    @Binding var authorName: String
    @Binding var authorEmail: String
    var tokenSection = TokenSection()
    var chooseDerivedData: () -> Void = {}
    var forgetDerivedData: () -> Void = {}
    var chooseGlobalIgnore: () -> Void = {}
    var forgetGlobalIgnore: () -> Void = {}
    var chooseGitConfig: () -> Void = {}
    var forgetGitConfig: () -> Void = {}
    var onTourReplayRequested: () -> Void = {}
    var didCopyTerminalCommand = false
    var onCopyTerminalCommand: () -> Void = {}
    @Binding var claudeCodeServerEnabled: Bool
    var claudeCodeServerStatus = MCPServerStatus.off
    var didCopyClaudeCodeCommand = false
    var onCopyClaudeCodeCommand: () -> Void = {}
    var onSupportRequested: () -> Void = {}
    var onTokenChange: (String) -> Void = { _ in }
    var onSaveToken: () -> Void = {}
    var onUseGitHubCLI: () -> Void = {}
    var onCopyCommand: () -> Void = {}

    init(
        watchesClipboard: Binding<Bool>,
        movesOnAfterMarking: Binding<Bool>,
        showsAnimations: Binding<Bool>,
        reviewTextSize: Binding<ReviewTextSize> = .constant(.standard),
        selectedSectionID: Binding<String> = .constant(SettingsSection.general.rawValue),
        derivedDataPath: String? = nil,
        globalIgnorePath: String? = nil,
        gitConfigPath: String? = nil,
        authorName: Binding<String> = .constant(""),
        authorEmail: Binding<String> = .constant(""),
        tokenSection: TokenSection = TokenSection(),
        chooseDerivedData: @escaping () -> Void = {},
        forgetDerivedData: @escaping () -> Void = {},
        chooseGlobalIgnore: @escaping () -> Void = {},
        forgetGlobalIgnore: @escaping () -> Void = {},
        chooseGitConfig: @escaping () -> Void = {},
        forgetGitConfig: @escaping () -> Void = {},
        onTourReplayRequested: @escaping () -> Void = {},
        didCopyTerminalCommand: Bool = false,
        onCopyTerminalCommand: @escaping () -> Void = {},
        claudeCodeServerEnabled: Binding<Bool> = .constant(false),
        claudeCodeServerStatus: MCPServerStatus = .off,
        didCopyClaudeCodeCommand: Bool = false,
        onCopyClaudeCodeCommand: @escaping () -> Void = {},
        onSupportRequested: @escaping () -> Void = {},
        onTokenChange: @escaping (String) -> Void = { _ in },
        onSaveToken: @escaping () -> Void = {},
        onUseGitHubCLI: @escaping () -> Void = {},
        onCopyCommand: @escaping () -> Void = {}
    ) {
        _watchesClipboard = watchesClipboard
        _movesOnAfterMarking = movesOnAfterMarking
        _showsAnimations = showsAnimations
        _reviewTextSize = reviewTextSize
        _selectedSectionID = selectedSectionID
        self.derivedDataPath = derivedDataPath
        self.globalIgnorePath = globalIgnorePath
        self.gitConfigPath = gitConfigPath
        _authorName = authorName
        _authorEmail = authorEmail
        self.tokenSection = tokenSection
        self.chooseDerivedData = chooseDerivedData
        self.forgetDerivedData = forgetDerivedData
        self.chooseGlobalIgnore = chooseGlobalIgnore
        self.forgetGlobalIgnore = forgetGlobalIgnore
        self.chooseGitConfig = chooseGitConfig
        self.forgetGitConfig = forgetGitConfig
        self.onTourReplayRequested = onTourReplayRequested
        self.didCopyTerminalCommand = didCopyTerminalCommand
        self.onCopyTerminalCommand = onCopyTerminalCommand
        _claudeCodeServerEnabled = claudeCodeServerEnabled
        self.claudeCodeServerStatus = claudeCodeServerStatus
        self.didCopyClaudeCodeCommand = didCopyClaudeCodeCommand
        self.onCopyClaudeCodeCommand = onCopyClaudeCodeCommand
        self.onSupportRequested = onSupportRequested
        self.onTokenChange = onTokenChange
        self.onSaveToken = onSaveToken
        self.onUseGitHubCLI = onUseGitHubCLI
        self.onCopyCommand = onCopyCommand
    }

    /// What the token row renders. A value rather than five more parameters, because the pane's
    /// initialiser is already at the width one can read.
    struct TokenSection: Equatable {
        var hasStoredToken = false
        var token = ""
        var failure: String?
        var canUseGitHubCLI = false
        var didCopyCommand = false
    }

    /// `selectedSectionID` mapped onto the sidebar's own type.
    private var selection: Binding<SettingsSection?> {
        Binding(
            get: { SettingsSection(persisted: selectedSectionID) },
            set: { selectedSectionID = ($0 ?? .general).rawValue }
        )
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: selection) { section in
                Label(section.title, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
            // Effective on the sidebar column's own content only — on the split view itself it
            // removes nothing, the same shape `ReviewView`'s sidebar takes.
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form {
                sectionBody(for: selection.wrappedValue ?? .general)
            }
            .formStyle(.grouped)
            .navigationTitle((selection.wrappedValue ?? .general).title)
        }
        .frame(minWidth: 680, idealWidth: 720, minHeight: 460, idealHeight: 520)
    }

    @ViewBuilder
    private func sectionBody(for section: SettingsSection) -> some View {
        switch section {
        case .general:
            GeneralSection(watchesClipboard: $watchesClipboard)
            TerminalSection(didCopyCommand: didCopyTerminalCommand, onCopy: onCopyTerminalCommand)
            ClaudeCodeSection(
                isEnabled: $claudeCodeServerEnabled,
                status: claudeCodeServerStatus,
                didCopyCommand: didCopyClaudeCodeCommand,
                onCopy: onCopyClaudeCodeCommand
            )
            GuidedTourSection(onTourReplayRequested: onTourReplayRequested)
            SupportSection(onSupportRequested: onSupportRequested)

        case .navigation:
            NavigationSection(movesOnAfterMarking: $movesOnAfterMarking)

        case .appearance:
            AppearanceSection(showsAnimations: $showsAnimations, reviewTextSize: $reviewTextSize)

        case .accounts:
            AccountsSection(
                authorName: $authorName,
                authorEmail: $authorEmail,
                tokenSection: tokenSection,
                onTokenChange: onTokenChange,
                onSaveToken: onSaveToken,
                onUseGitHubCLI: onUseGitHubCLI,
                onCopyCommand: onCopyCommand
            )

        case .git:
            GitSection(
                gitConfigPath: gitConfigPath,
                chooseGitConfig: chooseGitConfig,
                forgetGitConfig: forgetGitConfig,
                globalIgnorePath: globalIgnorePath,
                chooseGlobalIgnore: chooseGlobalIgnore,
                forgetGlobalIgnore: forgetGlobalIgnore
            )

        case .locations:
            LocationsSection(
                derivedDataPath: derivedDataPath,
                chooseDerivedData: chooseDerivedData,
                forgetDerivedData: forgetDerivedData
            )
        }
    }
}

#if DEBUG
#Preview("Settings") {
    ThemedPreview { _ in SettingsPaneStates() }
}

#Preview("Settings · dark") {
    ThemedPreview(.dark) { _ in SettingsPaneStates() }
}

/// Every settings section's body in one grouped form, without the sidebar — a `NavigationSplitView`
/// sidebar renders as an empty column through the `cacheDisplay` a reference is taken with
/// (measured against `PrototypeView`'s `SidebarSnapshotTests`, the same finding `PreviewCatalog`
/// already records for `ReviewView`'s own sidebar). Every switch on and every grant granted.
struct SettingsPaneStates: View {
    var body: some View {
        Form {
            GeneralSection(watchesClipboard: .constant(true))
            TerminalSection(didCopyCommand: false)
            ClaudeCodeSection(isEnabled: .constant(true), status: .listening(port: MCPServerControl.port))
            GuidedTourSection()
            SupportSection()
            NavigationSection(movesOnAfterMarking: .constant(true))
            AppearanceSection(showsAnimations: .constant(true), reviewTextSize: .constant(.standard))
            AccountsSection(
                authorName: .constant("Demo Reviewer"),
                authorEmail: .constant("demo@example.com"),
                tokenSection: SettingsPane.TokenSection(hasStoredToken: true, canUseGitHubCLI: true)
            )
            GitSection(
                gitConfigPath: "/Users/demo/.gitconfig",
                globalIgnorePath: "/Users/demo/.config/git/ignore"
            )
            LocationsSection(derivedDataPath: "/Users/demo/Library/Developer/Xcode/DerivedData")
        }
        .formStyle(.grouped)
    }
}

#Preview("Settings · sidebar") {
    SettingsPane(
        watchesClipboard: .constant(true),
        movesOnAfterMarking: .constant(true),
        showsAnimations: .constant(true),
        selectedSectionID: .constant(SettingsSection.accounts.rawValue),
        derivedDataPath: "/Users/demo/Library/Developer/Xcode/DerivedData",
        globalIgnorePath: "/Users/demo/.config/git/ignore",
        gitConfigPath: "/Users/demo/.gitconfig",
        authorName: .constant("Demo Reviewer"),
        authorEmail: .constant("demo@example.com"),
        tokenSection: SettingsPane.TokenSection(hasStoredToken: true, canUseGitHubCLI: true)
    )
    .environment(\.theme, .resolved(for: .light))
}
#endif
