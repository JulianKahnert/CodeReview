import ComposableArchitecture
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import Models
import Testing

@testable import ReviewUI

/// The preferences pane's entries, and what makes each a *setting* rather than a flag in one
/// window: `LaunchFeature` and `ReviewFeature` read the same `UserDefaults` keys (issues #101, #107).
///
/// `.dependencies` quarantines that store from every other suite, the way `LaunchFeatureTests`
/// quarantines the chooser's rows.
@Suite("Settings feature", .dependencies {
    $0.mcpServerControl.status = { .off }
    $0.mcpServerControl.statusUpdates = { AsyncStream { $0.finish() } }
})
@MainActor
struct SettingsFeatureTests {
    @Test("The switch writes the key the launch side reads", .tags(.clipboardWatchSetting))
    func theSwitchIsReadBackByTheLaunchSide() async {
        let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }

        // On by default: an offer nobody can find is an offer that was never made.
        #expect(store.state.watchesClipboard)
        #expect(LaunchFeature.State().watchesClipboard)

        await store.send(.watchesClipboardChanged(false)) {
            $0.$watchesClipboard.withLock { $0 = false }
        }

        // No relaunch, and no second mechanism: one key, and both halves are looking at it.
        #expect(LaunchFeature.State().watchesClipboard == false)

        await store.send(.watchesClipboardChanged(true)) {
            $0.$watchesClipboard.withLock { $0 = true }
        }

        #expect(LaunchFeature.State().watchesClipboard)
    }

    @Test("The marking switch writes the key the review side reads", .tags(.markAdvanceSetting))
    func theMarkingSwitchIsReadBackByTheReview() async {
        let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }

        // On by default: marking moves the reviewer on, exactly as `j` would.
        #expect(store.state.movesOnAfterMarking)
        #expect(ReviewFeature.State(review: .demoRepository).movesOnAfterMarking)

        await store.send(.movesOnAfterMarkingChanged(false)) {
            $0.$movesOnAfterMarking.withLock { $0 = false }
        }

        #expect(ReviewFeature.State(review: .demoRepository).movesOnAfterMarking == false)

        await store.send(.movesOnAfterMarkingChanged(true)) {
            $0.$movesOnAfterMarking.withLock { $0 = true }
        }

        #expect(ReviewFeature.State(review: .demoRepository).movesOnAfterMarking)
    }

    @Test("The animation switch writes the key the view layer reads", .tags(.showAnimationsSetting))
    func theAnimationSwitchIsReadBackByTheViewLayer() async {
        let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }
        // The same key `ResolvedMotion` holds, which is what turns the fold, the draw-on and the
        // glide off together — the review side no longer reads it at all.
        @Shared(.appStorage(SettingsFeature.showAnimationsKey)) var showsAnimations = true

        // On by default: the motion is the app's acknowledgement of a mark, not an extra.
        #expect(store.state.showsAnimations)
        #expect(showsAnimations)

        await store.send(.showAnimationsChanged(false)) {
            $0.$showsAnimations.withLock { $0 = false }
        }

        #expect(showsAnimations == false)

        await store.send(.showAnimationsChanged(true)) {
            $0.$showsAnimations.withLock { $0 = true }
        }

        #expect(showsAnimations)
    }

    @Test("The text size writes the key the app root reads", .tags(.textSizeSetting))
    func theTextSizeIsReadBackByTheAppRoot() async {
        let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }
        @Shared(.appStorage(SettingsFeature.reviewTextSizeKey)) var reviewTextSize = ReviewTextSize.standard

        #expect(store.state.reviewTextSize == .standard)
        #expect(reviewTextSize == .standard)

        await store.send(.reviewTextSizeChanged(.larger)) {
            $0.$reviewTextSize.withLock { $0 = .larger }
        }

        #expect(reviewTextSize == .larger)

        await store.send(.reviewTextSizeChanged(.standard)) {
            $0.$reviewTextSize.withLock { $0 = .standard }
        }

        #expect(reviewTextSize == .standard)
    }

    @Test("Granting DerivedData stores what `show`'s finder reads", .tags(.xcodeProjectDiscovery))
    func theGrantIsReadBackByTheReviewSide() async throws {
        // Granted through the same `WorkingTreeGrants` a repository is — the bookmark behind it
        // lives in the one store `ReviewAdapter.libGit2.show` reads below the seam, not a second
        // file.
        let folder = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.workingTreeGrants = .liveValue
        }
        store.exhaustivity = .off

        await store.send(.derivedDataChosen(folder))
        await store.receive(\.derivedDataGrantResponse)

        let label = folder.canonicalPath
        #expect(store.state.derivedDataLabel == label)
        #expect(store.state.derivedDataGrant != nil)

        await store.send(.derivedDataForgotten)

        #expect(store.state.derivedDataLabel == nil)
        #expect(store.state.derivedDataGrant == nil)
    }

    @Test("A label goes stale-to-nil the moment the pane re-reads a swept grant", .tags(.xcodeProjectDiscovery))
    func theLabelRefreshesAfterTheGrantIsSwept() async throws {
        // Nothing wires `LaunchFeature`'s sweep to this pane directly — it is a sibling reducer,
        // not a parent — so what has to hold is that `.onAppear` never trusts a cached label: the
        // one place it is set always re-reads the store, the same store the sweep itself prunes.
        let folder = try makeTemporaryFolder()
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.workingTreeGrants = .liveValue
            $0.gitHubTokenStore = .noToken
            $0.gitHubCLI.probe = { false }
        }
        store.exhaustivity = .off

        await store.send(.derivedDataChosen(folder))
        await store.receive(\.derivedDataGrantResponse)
        let grant = try #require(store.state.derivedDataGrant)

        // Gone from disk, then swept — the store-wide pass any activation runs (ADR-011) — without
        // the pane itself doing anything: it is not on screen to be told.
        try FileManager.default.removeItem(at: folder)
        let stale = await store.dependencies.workingTreeGrants.sweep([grant])
        #expect(stale == [grant])

        await store.send(.onAppear)

        #expect(store.state.derivedDataLabel == nil)
    }

    @Test("A grant the system will not write down changes nothing", .tags(.xcodeProjectDiscovery))
    func anUnmintableGrantChangesNothing() async {
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.workingTreeGrants.grantDirectly = { _ in nil }
        }

        await store.send(.derivedDataChosen(URL(filePath: "/Users/example/DerivedData")))
        await store.receive(\.derivedDataGrantResponse)

        #expect(store.state.derivedDataGrant == nil)
        #expect(store.state.derivedDataLabel == nil)
    }

    @Test("Granting a gitconfig file stores what identity resolution reads", .tags(.conclude))
    func theGitConfigGrantIsReadBack() async throws {
        let file = try makeTemporaryFolder().appending(path: ".gitconfig")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.workingTreeGrants = .liveValue
        }
        store.exhaustivity = .off

        await store.send(.gitConfigChosen(file))
        await store.receive(\.gitConfigGrantResponse)

        #expect(store.state.gitConfigLabel == file.canonicalPath)
        #expect(store.state.gitConfigGrant != nil)

        await store.send(.gitConfigForgotten)

        #expect(store.state.gitConfigLabel == nil)
        #expect(store.state.gitConfigGrant == nil)
    }

    @Test("Granting a global ignore file stores what the working-tree review reads", .tags(.globalIgnoreGrant))
    func theGlobalIgnoreGrantIsReadBack() async throws {
        let file = try makeTemporaryFolder().appending(path: "ignore")
        try Data(".DS_Store\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.workingTreeGrants = .liveValue
        }
        store.exhaustivity = .off

        await store.send(.globalIgnoreChosen(file))
        await store.receive(\.globalIgnoreGrantResponse)

        #expect(store.state.globalIgnoreLabel == file.canonicalPath)
        #expect(store.state.globalIgnoreGrant != nil)

        await store.send(.globalIgnoreForgotten)

        #expect(store.state.globalIgnoreLabel == nil)
        #expect(store.state.globalIgnoreGrant == nil)
    }

    @Test("Opening the pane says whether a token is stored, and probes for gh", .tags(.tokenReplacement))
    func openingThePaneReadsTheStoredToken() async {
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.gitHubCLI.probe = { true }
        }

        await store.send(.onAppear) { $0.hasStoredToken = true }
        // Nothing outside the card has ever probed `gh`, and the pane offers its button too.
        await store.receive(\.tokenEntry.appeared)
        await store.receive(\.tokenEntry.gitHubCLIAvailable) { $0.tokenEntry.canUseGitHubCLI = true }
    }

    @Test("Settings takes a new token with nothing waiting behind it", .tags(.tokenReplacement))
    func thePaneTakesANewTokenAndOpensNothing() async {
        let saved = LockIsolated<[String]>([])
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.gitHubTokenStore.save = { token in saved.withValue { $0.append(token) } }
        }

        await store.send(.tokenEntry(.tokenChanged("ghp_replacement"))) {
            $0.tokenEntry.token = "ghp_replacement"
        }
        await store.send(.tokenEntry(.saveTapped))
        // Saving stores the token and opens no review — exhaustivity is what proves nothing
        // followed — and the field does not stay holding a credential in a pane that stays open.
        await store.receive(\.tokenEntry.delegate.saved) {
            $0.hasStoredToken = true
            $0.tokenEntry.token = ""
        }

        #expect(saved.value == ["ghp_replacement"])
    }

    @Test("The Name and Email fallback fields write their own keys", .tags(.conclude))
    func authorFieldsWriteTheirKeys() async {
        let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }

        await store.send(.authorNameChanged("Ada Lovelace")) {
            $0.$authorName.withLock { $0 = "Ada Lovelace" }
        }
        await store.send(.authorEmailChanged("ada@example.com")) {
            $0.$authorEmail.withLock { $0 = "ada@example.com" }
        }
    }

    @Test("Selecting a section writes the raw value the sidebar reads back")
    func selectingASectionWritesTheRawValue() async {
        let store = TestStore(initialState: SettingsFeature.State()) { SettingsFeature() }

        #expect(store.state.selectedSectionID == SettingsSection.general.rawValue)

        await store.send(.sectionSelected(.accounts)) {
            $0.$selectedSectionID.withLock { $0 = SettingsSection.accounts.rawValue }
        }
    }

    @Test("An unknown stored section id falls back to General")
    func anUnknownStoredSectionFallsBackToGeneral() {
        #expect(SettingsSection(persisted: "not-a-real-section") == .general)
    }

    @Test("Show the Tour Again re-arms the guided tour and touches nothing else", .tags(.tourReplay))
    func showTheTourAgainRearmsTheGuidedTour() async {
        let rearmCount = LockIsolated(0)
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.guidedTour.rearm = { rearmCount.withValue { $0 += 1 } }
        }

        await store.send(.tourReplayRequested)

        #expect(rearmCount.value == 1)
    }

    @Test("Copying in Settings writes exactly the alias, and the row acknowledges it", .tags(.terminalCommand))
    func copyingTheAliasInSettings() async {
        let clock = TestClock()
        let written = LockIsolated<[String]>([])
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.pasteboard.write = { text in written.withValue { $0.append(text) } }
        }

        await store.send(.terminalCommandCopied) { $0.didCopyTerminalCommand = true }
        #expect(written.value == [TerminalCommand.alias])

        await clock.advance(by: .seconds(1.5))
        await store.receive(\.terminalCommandConfirmationFaded) { $0.didCopyTerminalCommand = false }
    }

    @Test("The Claude Code switch is off until the reviewer turns it on, and writes the key the launch reads", .tags(.claudeCodeServer))
    func theClaudeCodeSwitch() async {
        let asked = LockIsolated<[Bool]>([])
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.mcpServerControl.setEnabled = { enabled in
                asked.withValue { $0.append(enabled) }
                return enabled ? .listening(port: MCPServerControl.port) : .off
            }
        }
        // A listening port is the reviewer's decision, so nothing starts on a first run.
        #expect(store.state.claudeCodeServerEnabled == false)

        await store.send(.claudeCodeServerToggled(true)) {
            $0.$claudeCodeServerEnabled.withLock { $0 = true }
        }
        await store.receive(\.claudeCodeServerStatusChanged) { $0.serverStatus = .listening(port: 17234) }

        await store.send(.claudeCodeServerToggled(false)) {
            $0.$claudeCodeServerEnabled.withLock { $0 = false }
        }
        await store.receive(\.claudeCodeServerStatusChanged) { $0.serverStatus = .off }

        #expect(asked.value == [true, false])
    }

    @Test("Opening the pane reads what the server is doing, and a taken port is shown as the reason it gives", .tags(.claudeCodeServer))
    func theServerStatusIsShown() async {
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.mcpServerControl.status = { .failed(reason: "Port 17234 is in use by another app.") }
            $0.gitHubTokenStore.read = { nil }
            $0.gitHubCLI.probe = { false }
        }
        store.exhaustivity = .off

        await store.send(.onAppear)

        #expect(store.state.serverStatus == .failed(reason: "Port 17234 is in use by another app."))
    }

    @Test("An open pane follows the server, so a start that ends after the pane opened still shows", .tags(.claudeCodeServer))
    func theOpenPaneFollowsTheServer() async {
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.mcpServerControl.statusUpdates = {
                AsyncStream { continuation in
                    continuation.yield(.off)
                    continuation.yield(.listening(port: MCPServerControl.port))
                    continuation.finish()
                }
            }
            $0.gitHubTokenStore.read = { nil }
            $0.gitHubCLI.probe = { false }
        }
        store.exhaustivity = .off

        await store.send(.onAppear)
        await store.receive(\.claudeCodeServerStatusChanged, .off)
        await store.receive(\.claudeCodeServerStatusChanged, .listening(port: MCPServerControl.port))

        #expect(store.state.serverStatus == .listening(port: MCPServerControl.port))
    }

    @Test("A switch turned back off replaces a start that is still binding, so a late answer cannot overrule it", .tags(.claudeCodeServer))
    func aNewerChoiceReplacesAnOlderOne() async {
        let (hold, release) = AsyncStream.makeStream(of: Void.self)
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.mcpServerControl.setEnabled = { enabled in
                guard enabled else { return .off }
                for await _ in hold {}
                return .listening(port: MCPServerControl.port)
            }
        }
        store.exhaustivity = .off

        await store.send(.claudeCodeServerToggled(true))
        await store.send(.claudeCodeServerToggled(false))
        await store.receive(\.claudeCodeServerStatusChanged)
        release.finish()
        await store.finish()

        #expect(store.state.serverStatus == .off)
        #expect(store.state.claudeCodeServerEnabled == false)
    }

    @Test("Copying in Settings writes exactly the claude mcp add line, and the row acknowledges it", .tags(.claudeCodeServer))
    func copyingTheClaudeCodeLine() async {
        let clock = TestClock()
        let written = LockIsolated<[String]>([])
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.pasteboard.write = { text in written.withValue { $0.append(text) } }
        }

        await store.send(.claudeCodeCommandCopied) { $0.didCopyClaudeCodeCommand = true }
        #expect(written.value == ["claude mcp add --transport http codereview http://127.0.0.1:17234/mcp --scope user"])

        await clock.advance(by: .seconds(1.5))
        await store.receive(\.claudeCodeCommandConfirmationFaded) { $0.didCopyClaudeCodeCommand = false }
    }

    @Test("Support composes a mail to the app's author", .tags(.supportContact))
    func supportComposesAMail() async {
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: SettingsFeature.State()) {
            SettingsFeature()
        } withDependencies: {
            $0.webBrowser.open = { url in opened.withValue { $0.append(url) } }
        }

        await store.send(.supportRequested)

        #expect(
            opened.value == [URL(string: "mailto:support@kahnert.me?subject=CodeReview%20Support")]
        )
    }
}
