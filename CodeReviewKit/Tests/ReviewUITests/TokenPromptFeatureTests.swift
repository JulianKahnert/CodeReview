import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// `TokenPromptFeature` on its own — no door, no review. `LaunchFeatureTests` covers what opens
/// the prompt and what happens once it delegates back; this covers what the prompt itself does
/// with a token.
@Suite("Token prompt feature")
@MainActor
struct TokenPromptFeatureTests {
    private let pullRequest = DemoRepository.pullRequestURL

    @Test("Appearing probes for the GitHub CLI", .tags(.ghTokenHandover))
    func appearingProbesForTheCLI() async {
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { true }
        }

        await store.send(.appeared)
        await store.receive(\.gitHubCLIAvailable) { $0.canUseGitHubCLI = true }
    }

    @Test("Saving a token stores it and tells the door", .tags(.gitHubToken))
    func savingATokenStoresItAndDelegates() async {
        let saved = LockIsolated<[String]>([])
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        } withDependencies: {
            $0.gitHubTokenStore.save = { token in saved.withValue { $0.append(token) } }
        }

        // Trimmed: a token is routinely pasted out of a file, and a trailing newline would be
        // sent as part of the credential and refused.
        await store.send(.tokenChanged(" ghp_pasted\n")) { $0.token = " ghp_pasted\n" }
        await store.send(.saveTapped)
        await store.receive(\.delegate.saved, pullRequest)

        #expect(saved.value == ["ghp_pasted"])
    }

    @Test("An empty or blank token is never saved", .tags(.gitHubToken))
    func anEmptyTokenIsNotSaved() async {
        // `save` is left unimplemented, so a token reaching the store fails this test loudly.
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        }

        await store.send(.saveTapped)
        await store.send(.tokenChanged("   ")) { $0.token = "   " }
        await store.send(.saveTapped)
    }

    @Test("A keychain that refuses the token keeps the prompt up and says why", .tags(.gitHubToken))
    func aRefusedTokenKeepsThePrompt() async {
        let error = ReviewError.commandFailed(
            command: "keychain save",
            status: -25308,
            message: "User interaction is not allowed."
        )
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        } withDependencies: {
            $0.gitHubTokenStore.save = { _ in throw error }
        }

        await store.send(.tokenChanged("ghp_pasted")) { $0.token = "ghp_pasted" }
        // Nothing was stored, so no delegate fires: the prompt stays, with the reason.
        await store.send(.saveTapped) { $0.failure = error.localizedDescription }
    }

    @Test("Cancelling the prompt tells the door to dismiss it")
    func cancellingTellsTheDoorToDismiss() async {
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        }

        await store.send(.cancelTapped)
        await store.receive(\.delegate.dismissed)
    }

    @Test("The CLI's token is requested, filled in and saved", .tags(.ghTokenHandover))
    func theCLIsTokenIsFilledInAndSaved() async {
        let saved = LockIsolated<[String]>([])
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        } withDependencies: {
            $0.gitHubCLI.token = { "gho_from_the_cli\n" }
            $0.gitHubTokenStore.save = { token in saved.withValue { $0.append(token) } }
        }

        // Through the field a pasted token lands in, and out through the door that one leaves by.
        await store.send(.gitHubCLITokenRequested)
        await store.receive(\.tokenChanged) { $0.token = "gho_from_the_cli\n" }
        await store.receive(\.saveTapped)
        await store.receive(\.delegate.saved, pullRequest)

        // Copied into the Keychain rather than referenced, and trimmed like any pasted one: a
        // later `gh auth logout` reads here as a revoked token would (ADR-012).
        #expect(saved.value == ["gho_from_the_cli"])
    }

    @Test("gh with nothing to give leaves the prompt up, saying what gh said", .tags(.ghTokenHandover))
    func aGitHubCLIThatIsLoggedOutKeepsThePrompt() async {
        let error = ReviewError.commandFailed(
            command: "gh auth token",
            status: 1,
            message: "You are not logged into any GitHub hosts. Run gh auth login to authenticate."
        )
        // `save` is left unimplemented, so a token reaching the store fails this test loudly.
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        } withDependencies: {
            $0.gitHubCLI.token = { throw error }
        }

        await store.send(.gitHubCLITokenRequested)
        await store.receive(\.gitHubCLIFailed) { $0.failure = error.localizedDescription }
    }

    @Test("The token prompt copies gh auth token, and says it did for a moment", .tags(.ghTokenCommand))
    func theTokenPromptCopiesTheCommand() async {
        let clock = TestClock()
        let copied = LockIsolated<[String]>([])
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.pasteboard.write = { text in copied.withValue { $0.append(text) } }
        }

        await store.send(.commandCopied) { $0.didCopyCommand = true }
        // The *command*, not a token: this is the one copy in the app whose contents are safe to
        // leave on the pasteboard (ADR-012).
        copied.withValue { #expect($0 == ["gh auth token"]) }
        #expect(store.state.token.isEmpty == true)

        await clock.advance(by: .seconds(1.5))
        await store.receive(\.commandConfirmationFaded) { $0.didCopyCommand = false }
    }

    @Test("A second copy supersedes the first, so the older timer cannot cut it short", .tags(.ghTokenCommand))
    func aSecondCommandCopyRestartsTheConfirmation() async {
        let clock = TestClock()
        let store = TestStore(initialState: TokenPromptFeature.State(pullRequest: pullRequest)) {
            TokenPromptFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.pasteboard.write = { _ in }
        }

        await store.send(.commandCopied) { $0.didCopyCommand = true }
        await clock.advance(by: .seconds(1))
        await store.send(.commandCopied)

        // Where the first click's timer would have fired: cancelled with the click it belonged to.
        await clock.advance(by: .seconds(1))
        await clock.advance(by: .seconds(0.5))
        await store.receive(\.commandConfirmationFaded) { $0.didCopyCommand = false }
    }
}
