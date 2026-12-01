import ComposableArchitecture
import Foundation
import Models

/// `Space`'s destination regardless of which pane sent it (ADR-008): the parent resolves the
/// intent — it can read the whole child tree — and hands the target over as a payload, so this
/// feature reads nothing from its siblings and owns only `marksInFlight` and `markFailure`.
@Reducer
public struct MarkingFeature {
    @ObservableState
    public struct State: Equatable {
        let review: ReviewRef
        /// Marks that have left for the seam and not answered yet, by target. A second press on one
        /// of them would resolve its intent from the state the first has not flipped yet and stage
        /// the same region twice, so it is swallowed — the role `isSettlingEdit` plays for an edit
        /// in flight (ADR-010).
        @Shared var marksInFlight: Set<String>
        /// The parent's to write, and read here only to guard a landed mark against a file that has
        /// since left the diff — this feature never resolves an intent from it.
        private(set) var files: [ChangedFile] = []
        /// A refused *mark*'s report, on its own field so a later successful mark cannot wipe it.
        /// Cleared by the next mark that lands and by moving away from the file it happened on —
        /// the second clearing is the parent's, in the selection orchestration.
        var markFailure: MarkFailureContent?

        public init(review: ReviewRef, marksInFlight: Shared<Set<String>>, files: [ChangedFile] = []) {
            self.review = review
            _marksInFlight = marksInFlight
            self.files = files
        }

        /// The parent's write.
        mutating func setFiles(_ files: [ChangedFile]) {
            self.files = files
        }

        /// The clearing that belongs to *leaving* the file the refusal happened on, part of the
        /// parent's selection orchestration. A selection landing back on that file is the refusal
        /// arriving after an optimistic step, not the reviewer walking away from it (ADR-009).
        mutating func selectionWillChange(landingOn path: ChangedFile.ID?) {
            guard markFailure?.path != path else { return }
            markFailure = nil
        }

        public var markFailureBanner: MarkFailureContent? { markFailure }
    }

    public enum Action {
        case markRequested(MarkTarget, viewed: Bool, review: ReviewRef)
        /// The index took the mark: the value the seam wrote, which the state may now show. The
        /// review rides along so an answer from a review the reviewer has already left cannot
        /// land in the one that replaced it.
        case markApplied(MarkTarget, Bool, review: ReviewRef)
        /// It refused. Carried as the message rather than the error because that is all the
        /// banner shows, and it makes the refusal assertable.
        case markFailed(MarkTarget, message: String, review: ReviewRef)
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            /// The optimistic fold's target, resolved before the seam answers.
            case began(MarkTarget, viewed: Bool)
            /// The write landed: the parent applies it to `files` and the diff drops the matching
            /// overrides.
            case applied(MarkTarget, viewed: Bool)
            /// The write was refused: the diff's optimistic fold springs back open.
            case refused(MarkTarget)
        }
    }

    @Dependency(\.reviewAdapter) var reviewAdapter

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .markRequested(target, viewed, review):
                // A second press on a mark still in flight would resolve its intent from the
                // state the first has not flipped yet and stage the same region twice, so it is
                // swallowed rather than queued (ADR-010's gate, one level down).
                guard state.$marksInFlight.withLock({ $0.insert(target.key).inserted }) else { return .none }
                return .merge(
                    .send(.delegate(.began(target, viewed: viewed))),
                    mark(target, viewed: viewed, in: review)
                )

            case let .markApplied(target, viewed, review):
                // Guarded like its siblings: `AppFeature` replaces the review non-nil → non-nil, so
                // nothing cancels the effect a review the reviewer has left had in flight, and its
                // answer must not flip a checkbox — or raise a banner — in the one that replaced it.
                guard review == state.review else { return .none }
                state.$marksInFlight.withLock { _ = $0.remove(target.key) }
                // A banner from a refusal on a file this answer has nothing to do with survives a
                // mark whose own file has since left the diff; the parent's `applyMark`
                // leaves that one alone too, and restarts the read either way.
                if state.files.contains(where: { $0.id == target.path }) {
                    state.markFailure = nil
                }
                return .send(.delegate(.applied(target, viewed: viewed)))

            case let .markFailed(target, message, review):
                guard review == state.review else { return .none }
                state.$marksInFlight.withLock { _ = $0.remove(target.key) }
                state.markFailure = MarkFailureContent(path: target.path, detail: message)
                return .send(.delegate(.refused(target)))

            case .delegate:
                return .none
            }
        }
    }

    /// No subscription restart, unlike an edit's: the mark's value is already in the state, and
    /// the watcher sees the index change by itself — `[ChangedFile]` equality includes viewed, so
    /// a `git add` that changes no diff content is precisely not nothing (ADR-009). Restarting the
    /// subscription is the parent's job, on `.applied` — see the pitfall in `ReviewFeature`.
    private func mark(_ target: MarkTarget, viewed: Bool, in review: ReviewRef) -> Effect<Action> {
        .run { [reviewAdapter] send in
            do {
                try await reviewAdapter.setViewed(review, target, viewed)
                await send(.markApplied(target, viewed, review: review))
            } catch is CancellationError {
                // The review went away, not the index: a banner would be reporting the reviewer's
                // own navigation back to them.
            } catch {
                // `ReviewError.markRefused` composes the path into its own description and nothing
                // else does, so the reason alone is taken: the banner names the file itself.
                var message = error.localizedDescription
                if case let ReviewError.markRefused(_, reason) = error {
                    message = reason
                }
                await send(.markFailed(target, message: message, review: review))
            }
        }
    }
}
