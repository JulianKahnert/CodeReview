import ComposableArchitecture
import Foundation
import Models

/// One pasted token, and the pull request waiting for it where there is one (*Set up a GitHub
/// token*). Settings' own token row raises the same prompt with nothing waiting behind it, which
/// is what the optional carries (ADR-012).
@Reducer
public struct TokenPromptFeature {
    @ObservableState
    public struct State: Equatable {
        /// Stashed here rather than beside `LaunchFeature`'s own state, so the two cannot get out
        /// of step: this prompt exists *because* that review could not be opened. `nil` when
        /// nothing is waiting — a token replaced from Settings opens no review.
        public let pullRequest: URL?
        public var token = ""
        /// Why the Keychain would not take it, or why `gh` had no token to give. The prompt stays
        /// up: nothing was stored, and the review behind it would fail on its first call with the
        /// error this prompt answers.
        public var failure: String?
        /// Whether the prompt offers the GitHub CLI's token (ADR-012). Answered by an effect when
        /// the prompt appears, so a machine without `gh` gets exactly today's prompt rather than
        /// a button that could only fail.
        public var canUseGitHubCLI = false
        /// Whether `gh auth token` has just been put on the pasteboard, so the row can say so for a
        /// moment. The same feedback the diff band's path copy gives, for the same reason: a copy
        /// with no acknowledgement leaves the reviewer clicking it twice (ADR-012).
        public var didCopyCommand = false

        public init(pullRequest: URL?) {
            self.pullRequest = pullRequest
        }
    }

    public enum Action {
        /// Asked as the prompt appears rather than at launch: locating `gh` costs a process, and
        /// the only place the answer is ever read is this prompt.
        case appeared
        /// Reducer-owned like the edit buffer is, so a test can assert what was typed.
        case tokenChanged(String)
        case saveTapped
        case cancelTapped
        /// Whether this machine has a `gh` the prompt can offer (ADR-012).
        case gitHubCLIAvailable(Bool)
        case gitHubCLITokenRequested
        /// `gh auth token` was clicked: the command onto the pasteboard, not the token. This is the
        /// path for a machine where the app cannot run `gh` itself but the reviewer can — the
        /// sandbox refusing the launch is exactly that machine (ADR-012).
        case commandCopied
        case commandConfirmationFaded
        /// `gh`'s own sentence for why it had no token — logged out, or a keyring it could not
        /// open. A token `gh` *does* hand over travels the one path a pasted one does, through
        /// `.tokenChanged` into the prompt's field state and never into a log, so its exposure is
        /// exactly the paste path's — no more, and no less.
        case gitHubCLIFailed(String)
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            case saved(pullRequest: URL?)
            case dismissed
        }
    }

    @Dependency(\.continuousClock) var clock
    @Dependency(\.gitHubCLI) var gitHubCLI
    @Dependency(\.gitHubTokenStore) var gitHubTokenStore
    @Dependency(\.pasteboard) var pasteboard

    /// How long the pasteboard confirmation stays up. The diff band's own duration (ADR-012):
    /// two copies in one app that acknowledged themselves for different lengths of time would read
    /// as two different mechanisms.
    private static let copyConfirmation: Duration = .seconds(1.5)

    /// Both `gh` effects, under one id: neither may outlive the prompt they belong to. `.ifLet`
    /// cancels both when the parent nils this feature's state, which is what enforces "a token
    /// answered after its prompt is gone reaches no later prompt".
    private enum CancelID { case gitHubCLI, commandConfirmation }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .appeared:
                return .run { [gitHubCLI] send in await send(.gitHubCLIAvailable(gitHubCLI.probe())) }
                    .cancellable(id: CancelID.gitHubCLI, cancelInFlight: true)

            case let .tokenChanged(token):
                state.token = token
                return .none

            case .saveTapped:
                // Trimmed because a token is routinely pasted out of a file or a browser field,
                // and a trailing newline would be sent as part of the credential and refused.
                let token = state.token.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty else { return .none }
                do {
                    try gitHubTokenStore.save(token)
                } catch {
                    state.failure = error.localizedDescription
                    return .none
                }
                return .send(.delegate(.saved(pullRequest: state.pullRequest)))

            case .cancelTapped:
                return .send(.delegate(.dismissed))

            case let .gitHubCLIAvailable(isAvailable):
                state.canUseGitHubCLI = isAvailable
                return .none

            case .gitHubCLITokenRequested:
                state.failure = nil
                return .run { [gitHubCLI] send in
                    // Into the field a pasted token lands in, and out through the door that one
                    // leaves by: one place decides what a token means, and only one saves it.
                    await send(.tokenChanged(try await gitHubCLI.token()))
                    await send(.saveTapped)
                } catch: { error, send in
                    await send(.gitHubCLIFailed(error.localizedDescription))
                }
                .cancellable(id: CancelID.gitHubCLI, cancelInFlight: true)

            case .commandCopied:
                // The command, never a token: this is the one copy in the app that puts something on
                // the pasteboard which is safe to leave there.
                pasteboard.write(GitHubCLI.command)
                state.didCopyCommand = true
                return .run { [clock] send in
                    try await clock.sleep(for: Self.copyConfirmation)
                    await send(.commandConfirmationFaded)
                }
                // A second click supersedes the first, or the older timer takes the newer
                // confirmation down early — the diff band's rule, one screen over.
                .cancellable(id: CancelID.commandConfirmation, cancelInFlight: true)

            case .commandConfirmationFaded:
                state.didCopyCommand = false
                return .none

            case let .gitHubCLIFailed(message):
                state.failure = message
                return .none

            case .delegate:
                return .none
            }
        }
    }
}
