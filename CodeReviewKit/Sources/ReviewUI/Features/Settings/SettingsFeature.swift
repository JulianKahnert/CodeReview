import ComposableArchitecture
import Foundation
import Models

/// The preferences pane's switches, the DerivedData grant, the global ignore grant, the gitconfig
/// identity grant and the GitHub token. A reducer rather than the view holding the storage, because each entry is state
/// another side of the app reads too.
@Reducer
struct SettingsFeature {
    /// The one `UserDefaults` key the pane writes and ``LaunchFeature`` reads. Declared once: two
    /// spellings of it would be a switch that silently does nothing.
    static let watchesClipboardKey = "watchClipboardForPullRequests"
    /// The same seam for ``ReviewFeature``, which reads this one (*Mark what you have read*).
    static let moveOnAfterMarkingKey = "moveOnAfterMarking"
    /// The same seam again, for ``ReviewFeature`` and for every root that writes
    /// ``EnvironmentValues/animatesMotion``.
    static let showAnimationsKey = "showAnimations"
    /// The same seam, for `AppView`, which sizes the file list and the diff pane from it.
    static let reviewTextSizeKey = "reviewTextSize"
    /// The DerivedData grant's id — granted through `WorkingTreeGrants` exactly as a repository
    /// is, so the bookmark behind it lives in the one store rather than a second file.
    static let derivedDataGrantKey = "derivedDataGrant"
    /// The granted gitconfig file's id, read in isolation for `user.name`/`user.email` (the
    /// conclude ADR) — the same store, the same shape, one more role.
    static let gitConfigGrantKey = "gitConfigGrant"
    /// The granted global ignore file's id, whose rules the working-tree review adds to the
    /// repository's own (ADR-007).
    static let globalIgnoreGrantKey = "globalIgnoreGrant"
    /// The manual identity fallback, read when no gitconfig is granted or it names neither key.
    static let authorNameKey = "authorName"
    static let authorEmailKey = "authorEmail"
    /// The sidebar section the window reopens on — read by ``LaunchFeature`` too, so *Set Up a
    /// Token…* can land the window on Accounts before ``SettingsFeature`` itself ever loads.
    static let selectedSectionKey = "settingsSection"

    @ObservableState
    struct State: Equatable {
        @Shared(.appStorage(SettingsFeature.watchesClipboardKey)) var watchesClipboard = true
        @Shared(.appStorage(SettingsFeature.moveOnAfterMarkingKey)) var movesOnAfterMarking = true
        @Shared(.appStorage(SettingsFeature.showAnimationsKey)) var showsAnimations = true
        @Shared(.appStorage(SettingsFeature.reviewTextSizeKey)) var reviewTextSize = ReviewTextSize.standard
        @Shared(.appStorage(SettingsFeature.derivedDataGrantKey)) var derivedDataGrant: GrantID?
        @Shared(.appStorage(SettingsFeature.gitConfigGrantKey)) var gitConfigGrant: GrantID?
        @Shared(.appStorage(SettingsFeature.globalIgnoreGrantKey)) var globalIgnoreGrant: GrantID?
        @Shared(.appStorage(SettingsFeature.authorNameKey)) var authorName = ""
        @Shared(.appStorage(SettingsFeature.authorEmailKey)) var authorEmail = ""
        @Shared(.appStorage(SettingsFeature.selectedSectionKey)) var selectedSectionID = SettingsSection.general.rawValue
        /// What the pane shows for each grant. Read through `WorkingTreeGrants.label`, which a
        /// `State` cannot call on its own, so both are refreshed on `.onAppear` and after their
        /// own response rather than derived here.
        var derivedDataLabel: String?
        var gitConfigLabel: String?
        var globalIgnoreLabel: String?
        /// The token row, which is the prompt's own reducer with nothing waiting behind it
        /// (ADR-012) — so the paste, the `gh` hand-over and the Keychain's refusal are the card's,
        /// asked for in the pane instead of at a door.
        var tokenEntry = TokenPromptFeature.State(pullRequest: nil)
        /// Whether the Keychain holds one, read on `.onAppear` for the reason the two labels are.
        var hasStoredToken = false
        /// Settings ▸ General ▸ Terminal's own copy acknowledgement — plain state, since nothing
        /// outside the pane reads it.
        var didCopyTerminalCommand = false
        /// Whether Claude Code may reach the app. Read again at launch (`ClaudeCodeLaunch.restore`),
        /// which is why it lives in the defaults rather than here.
        @Shared(.appStorage(MCPServerControl.enabledKey)) var claudeCodeServerEnabled = false
        /// What the server last said about itself — a port taken by another app shows up here.
        var serverStatus = MCPServerStatus.off
        var didCopyClaudeCodeCommand = false
    }

    enum Action {
        case onAppear
        case watchesClipboardChanged(Bool)
        case movesOnAfterMarkingChanged(Bool)
        case showAnimationsChanged(Bool)
        case reviewTextSizeChanged(ReviewTextSize)
        /// The DerivedData panel's answer — the pane runs it, this asks `WorkingTreeGrants` for a
        /// direct grant (no walk — the panel already named exactly the folder wanted).
        case derivedDataChosen(URL)
        /// What the ask above came back with. The write, the label, and the previous grant's
        /// release all belong to the reducer, not the effect that only fetched the outcome:
        /// a `@Shared` mutation stays a state transition this reducer owns, never a
        /// side effect racing whatever else touches `derivedDataGrant` while `.run` is in flight.
        case derivedDataGrantResponse(GrantID?)
        case derivedDataForgotten
        /// The gitconfig panel's answer — the same direct-grant shape as DerivedData's, since a
        /// config file is not a repository either.
        case gitConfigChosen(URL)
        case gitConfigGrantResponse(GrantID?)
        case gitConfigForgotten
        /// The global ignore file's panel answer — the same direct grant again.
        case globalIgnoreChosen(URL)
        case globalIgnoreGrantResponse(GrantID?)
        case globalIgnoreForgotten
        case authorNameChanged(String)
        case authorEmailChanged(String)
        case sectionSelected(SettingsSection)
        /// Settings ▸ General ▸ *Show the Tour Again* — re-arms the guided tour's own five steps.
        /// The chooser's token tip (#143) keeps the eligibility rules it was given.
        case tourReplayRequested
        /// Settings ▸ General ▸ the support address — composes a mail to the app's author.
        case supportRequested
        /// Settings ▸ General ▸ Terminal — the alias line was clicked, so it goes onto the pasteboard.
        case terminalCommandCopied
        case terminalCommandConfirmationFaded
        /// Settings ▸ General ▸ Claude Code's switch: the choice is written first, then the server is
        /// told, so a launch that finds the server off after a crash still knows what was asked.
        case claudeCodeServerToggled(Bool)
        case claudeCodeServerStatusChanged(MCPServerStatus)
        case claudeCodeCommandCopied
        case claudeCodeCommandConfirmationFaded
        case tokenEntry(TokenPromptFeature.Action)
    }

    @Dependency(\.gitHubTokenStore) var gitHubTokenStore
    @Dependency(\.workingTreeGrants) var workingTreeGrants
    @Dependency(\.guidedTour) var guidedTour
    @Dependency(\.webBrowser) var webBrowser
    @Dependency(\.pasteboard) var pasteboard
    @Dependency(\.continuousClock) var clock
    @Dependency(\.mcpServerControl) var mcpServerControl

    /// The token prompt's own duration (ADR-012), so every copy in this app reads as the same
    /// mechanism.
    private static let copyConfirmation: Duration = .seconds(1.5)

    private enum CancelID { case terminalCommandConfirmation, claudeCodeCommandConfirmation, server, serverStatus }

    var body: some ReducerOf<Self> {
        Scope(state: \.tokenEntry, action: \.tokenEntry) { TokenPromptFeature() }
        Reduce { state, action in
            switch action {
            case .onAppear:
                state.derivedDataLabel = state.derivedDataGrant.flatMap(workingTreeGrants.label)
                state.gitConfigLabel = state.gitConfigGrant.flatMap(workingTreeGrants.label)
                state.globalIgnoreLabel = state.globalIgnoreGrant.flatMap(workingTreeGrants.label)
                // Read to find out whether there *is* one; the double optional is `try?` over a
                // call that already answers with one, and unreadable reads as absent (ADR-012).
                state.hasStoredToken = (try? gitHubTokenStore.read()).flatMap(\.self)?.isEmpty == false
                state.serverStatus = mcpServerControl.status()
                // Followed, not read once: a start still binding or a listener that dies changes it while the pane is open.
                let followServer: Effect<Action> = .run { [mcpServerControl] send in
                    for await status in mcpServerControl.statusUpdates() {
                        await send(.claudeCodeServerStatusChanged(status))
                    }
                }
                .cancellable(id: CancelID.serverStatus, cancelInFlight: true)
                // Nothing outside the card has ever probed `gh`, and the pane offers its button too.
                return .merge(.send(.tokenEntry(.appeared)), followServer)

            case let .watchesClipboardChanged(watches):
                state.$watchesClipboard.withLock { $0 = watches }
                return .none

            case let .movesOnAfterMarkingChanged(moves):
                state.$movesOnAfterMarking.withLock { $0 = moves }
                return .none

            case let .showAnimationsChanged(shows):
                state.$showsAnimations.withLock { $0 = shows }
                return .none

            case let .reviewTextSizeChanged(size):
                state.$reviewTextSize.withLock { $0 = size }
                return .none

            case let .derivedDataChosen(folder):
                return .run { [workingTreeGrants] send in
                    await send(.derivedDataGrantResponse(workingTreeGrants.grantDirectly(folder)))
                }

            case let .derivedDataGrantResponse(grant):
                guard let grant else { return .none }
                let previous = state.derivedDataGrant
                state.$derivedDataGrant.withLock { $0 = grant }
                state.derivedDataLabel = workingTreeGrants.label(grant)
                // The new grant is written and shown before the old one goes back, the same order
                // a repository's own replacement holds to (issue #48).
                if let previous {
                    workingTreeGrants.release(previous)
                }
                return .none

            case .derivedDataForgotten:
                if let grant = state.derivedDataGrant {
                    workingTreeGrants.release(grant)
                }
                state.$derivedDataGrant.withLock { $0 = nil }
                state.derivedDataLabel = nil
                return .none

            case let .gitConfigChosen(file):
                return .run { [workingTreeGrants] send in
                    await send(.gitConfigGrantResponse(workingTreeGrants.grantDirectly(file)))
                }

            case let .gitConfigGrantResponse(grant):
                guard let grant else { return .none }
                let previous = state.gitConfigGrant
                state.$gitConfigGrant.withLock { $0 = grant }
                state.gitConfigLabel = workingTreeGrants.label(grant)
                if let previous {
                    workingTreeGrants.release(previous)
                }
                return .none

            case .gitConfigForgotten:
                if let grant = state.gitConfigGrant {
                    workingTreeGrants.release(grant)
                }
                state.$gitConfigGrant.withLock { $0 = nil }
                state.gitConfigLabel = nil
                return .none

            case let .globalIgnoreChosen(file):
                return .run { [workingTreeGrants] send in
                    await send(.globalIgnoreGrantResponse(workingTreeGrants.grantDirectly(file)))
                }

            case let .globalIgnoreGrantResponse(grant):
                guard let grant else { return .none }
                let previous = state.globalIgnoreGrant
                state.$globalIgnoreGrant.withLock { $0 = grant }
                state.globalIgnoreLabel = workingTreeGrants.label(grant)
                if let previous {
                    workingTreeGrants.release(previous)
                }
                return .none

            case .globalIgnoreForgotten:
                if let grant = state.globalIgnoreGrant {
                    workingTreeGrants.release(grant)
                }
                state.$globalIgnoreGrant.withLock { $0 = nil }
                state.globalIgnoreLabel = nil
                return .none

            case let .authorNameChanged(name):
                state.$authorName.withLock { $0 = name }
                return .none

            case let .authorEmailChanged(email):
                state.$authorEmail.withLock { $0 = email }
                return .none

            case let .sectionSelected(section):
                state.$selectedSectionID.withLock { $0 = section.rawValue }
                return .none

            case .tourReplayRequested:
                return .run { [guidedTour] _ in await guidedTour.rearm() }

            case .supportRequested:
                guard let mail = SupportContact.mailURL else { return .none }
                return .run { [webBrowser] _ in webBrowser.open(mail) }

            case .terminalCommandCopied:
                pasteboard.write(TerminalCommand.alias)
                state.didCopyTerminalCommand = true
                return .run { [clock] send in
                    try await clock.sleep(for: Self.copyConfirmation)
                    await send(.terminalCommandConfirmationFaded)
                }
                .cancellable(id: CancelID.terminalCommandConfirmation, cancelInFlight: true)

            case .terminalCommandConfirmationFaded:
                state.didCopyTerminalCommand = false
                return .none

            case let .claudeCodeServerToggled(enabled):
                state.$claudeCodeServerEnabled.withLock { $0 = enabled }
                // A newer choice replaces an older one still starting, so a slow bind cannot report
                // after the switch was turned back off.
                return .run { [mcpServerControl] send in
                    await send(.claudeCodeServerStatusChanged(await mcpServerControl.setEnabled(enabled)))
                }
                .cancellable(id: CancelID.server, cancelInFlight: true)

            case let .claudeCodeServerStatusChanged(status):
                state.serverStatus = status
                return .none

            case .claudeCodeCommandCopied:
                pasteboard.write(MCPServerControl.commandLine)
                state.didCopyClaudeCodeCommand = true
                return .run { [clock] send in
                    try await clock.sleep(for: Self.copyConfirmation)
                    await send(.claudeCodeCommandConfirmationFaded)
                }
                .cancellable(id: CancelID.claudeCodeCommandConfirmation, cancelInFlight: true)

            case .claudeCodeCommandConfirmationFaded:
                state.didCopyClaudeCodeCommand = false
                return .none

            case .tokenEntry(.delegate(.saved)):
                state.hasStoredToken = true
                // Cleared rather than left holding a credential in a pane that stays open.
                state.tokenEntry.token = ""
                return .none

            case .tokenEntry:
                return .none
            }
        }
    }
}
