import ComposableArchitecture
import Foundation
import Models

/// The verdict overlay, up between `⌘⏎` and the answer the seam gives (*Comment on a pull request*).
/// Not a `Focus` case on the parent: while it is up the keyboard is driving neither pane, and the
/// pane it returns to is the one it left. Present only while the overlay is.
@Reducer
public struct SubmitReviewFeature {
    @ObservableState
    public struct State: Equatable {
        let review: ReviewRef
        /// What Claude Code proposed and the reviewer has not judged, which submitting clears: the
        /// card says so before it happens.
        let openProposals: Int
        let openHints: Int
        /// Starts on `review.defaultVerdict` — *Comment* for a pull request, so a double `⌘⏎`
        /// approves nothing — unless the caller names a verdict, as a catalogued state that shows an
        /// Approve the host refused does.
        public var choice: ReviewVerdict
        /// The text the verdict carries — a working tree's commit message, a pull request's review
        /// comment. One parameter at the seam, and the review kind is what says which.
        public var message = ""
        /// Whether the box under the verdicts holds the keyboard. Not a `Focus` case, for the
        /// layer's own reason (ADR-008); `hasHandedOverKeyboard` reads it so the review stands
        /// aside.
        public private(set) var isWritingComment = false
        /// The host's own words when it refused the submission, verbatim.
        var failure: String?
        /// True from the moment a verdict leaves for the seam until it answers, which is what
        /// makes a second `⏎` a press the prompt swallows rather than a second review submitted.
        private(set) var isSubmitting = false

        public init(review: ReviewRef, choice: ReviewVerdict? = nil, openProposals: Int = 0, openHints: Int = 0) {
            self.review = review
            self.openProposals = openProposals
            self.openHints = openHints
            self.choice = choice ?? review.defaultVerdict
        }

        /// `j`/`k` in the overlay: the same motions, over the verdicts this review offers. Stops at
        /// both ends.
        mutating func moveVerdict(by offset: Int) {
            choice = FileTreeFeature.step(from: choice, by: offset, in: review.availableVerdicts) ?? choice
        }

        /// Whether this verdict may go out with an empty box. GitHub refuses a wordless *Comment*
        /// only — *Approve* and *Request changes* both go out empty — and a commit has to be worded.
        var messageIsRequired: Bool {
            review.isPullRequest ? choice == .comment : true
        }

        var messageIsMissing: Bool {
            messageIsRequired && message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        /// The verdict this press submits, or `nil` when one is already on its way or the box it
        /// needs is empty.
        mutating func beginSubmit() -> ReviewVerdict? {
            guard !isSubmitting, !messageIsMissing else { return nil }
            isSubmitting = true
            failure = nil
            return choice
        }

        mutating func finishSubmit() {
            isSubmitting = false
        }

        /// The overlay stays up: the review was not submitted, and taking the way to try again
        /// off the screen would leave the reviewer to guess that.
        mutating func rejectSubmit(with error: any Error) {
            isSubmitting = false
            failure = error.localizedDescription
        }

        /// `Esc` out of the overlay. Refused while a verdict is in flight: it has left, and
        /// closing the overlay would claim it had not.
        func canCancel() -> Bool { !isSubmitting }

        mutating func setWriting(_ isWriting: Bool) { isWritingComment = isWriting }
    }

    public enum Action {
        case nextVerdictRequested
        case previousVerdictRequested
        case verdictChosen(ReviewVerdict)
        case messageChanged(String)
        /// The box took or lost the keyboard: a click into it, or the `Esc` that leaves it.
        case writingChanged(Bool)
        case confirmed
        case cancelRequested
        case submitted(Result<Void, any Error>, review: ReviewRef)
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            /// The verdict left for good, on success or on a cancel the state allowed: the parent
            /// nils this feature's state. A refusal delegates nothing, and the overlay stays up.
            case finished
            /// Submitting moves the reviewer's own state on the host, so the parent restarts the
            /// read the same way a landed edit does (ADR-010's write gate) — success only; a
            /// cancel published nothing for a later read to reflect.
            case reReadRequested
        }
    }

    @Dependency(\.reviewAdapter) var reviewAdapter

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .nextVerdictRequested:
                state.moveVerdict(by: 1)
                return .none

            case .previousVerdictRequested:
                state.moveVerdict(by: -1)
                return .none

            case let .verdictChosen(verdict):
                state.choice = verdict
                return .none

            case let .messageChanged(message):
                state.message = message
                return .none

            case let .writingChanged(isWriting):
                state.setWriting(isWriting)
                return .none

            case .confirmed:
                guard let verdict = state.beginSubmit() else {
                    // A verdict that needs words and has none puts the caret where they go: the box
                    // has no other keyboard route, and a press that did nothing would look like a
                    // dead key.
                    guard state.messageIsMissing else { return .none }
                    state.setWriting(true)
                    return .none
                }
                return submit(verdict, message: state.message, to: state.review)

            case .cancelRequested:
                guard state.canCancel() else { return .none }
                return .send(.delegate(.finished))

            case let .submitted(.success, review):
                guard review == state.review else { return .none }
                state.finishSubmit()
                // `.reReadRequested` first, and never merged with `.finished`: an `.ifLet` routes
                // by state, and `.finished` is what nils this feature's — a `.merge` runs both
                // concurrently, so nothing would guarantee `.reReadRequested` still had a child to
                // route to.
                return .concatenate(.send(.delegate(.reReadRequested)), .send(.delegate(.finished)))

            case let .submitted(.failure(error), review):
                guard review == state.review else { return .none }
                state.rejectSubmit(with: error)
                return .none

            case .delegate:
                return .none
            }
        }
    }

    private func submit(_ verdict: ReviewVerdict, message: String, to review: ReviewRef) -> Effect<Action> {
        .run { [reviewAdapter] send in
            do {
                try await reviewAdapter.conclude(review, verdict, message)
                await send(.submitted(.success(()), review: review))
            } catch {
                await send(.submitted(.failure(error), review: review))
            }
        }
    }
}
