import ComposableArchitecture
import Foundation
import Models

/// The review lifecycle: what is on screen, and the grants behind it. Getting there in the first
/// place — the chooser, both open doors, the root-grant flow and the token prompt — is
/// ``LaunchFeature``'s; this reducer only installs what it delegates.
@Reducer
public struct AppFeature {
    @ObservableState
    public struct State: Equatable {
        public var review: ReviewFeature.State?
        public var launch = LaunchFeature.State()
        /// How many times Claude Code has asked this window for a new one: a count, for `repositoryPanelRequests`'
        /// reason, since the reducer asks and the shell opens.
        public var newWindowRequests = 0
        /// What every window of this process has open, counted process-wide. Written
        /// here because this is the only reducer that installs and drops a review.
        @Shared(.reviewsOnScreen) var reviewsOnScreen = ReviewsOnScreen()
        @Shared(.appStorage("diffContextLines")) var storedContextLines: Int?

        public init(review: ReviewFeature.State? = nil) {
            self.review = review
        }

        /// The size a previous review was left at, or the default on a first run.
        var storedContext: DiffContext {
            storedContextLines.map(DiffContext.init(lines:)) ?? .default
        }

        /// What this window is called: the review in it, or the app itself on the chooser. Resolved
        /// here rather than in the shell for — and it is load-bearing now that
        /// there can be several windows, because the Window menu is where two reviews are told
        /// apart.
        ///
        /// A pull request is named by its own title once one has been read; `owner/repo #123` is
        /// what stands there until then, and what the subtitle carries afterwards.
        public var windowTitle: String {
            guard let review else { return "CodeReview" }
            return pullRequestNaming(for: review)?.title ?? review.displayName
        }

        /// The line under the title, and empty wherever the title already says this: a working
        /// tree, the chooser, and a pull request whose own title has not been read yet.
        public var windowSubtitle: String {
            review.flatMap(pullRequestNaming)?.subtitle ?? ""
        }

        /// `nil` before the pull request's facts arrive (or for a working tree, which has none) —
        /// both read the same as "nothing to name it by yet", the address standing in until then.
        private func pullRequestNaming(for review: ReviewFeature.State) -> PullRequestNaming? {
            guard let pullRequest = review.pullRequest else { return nil }
            return PullRequestNaming(title: pullRequest.title, address: review.displayName)
        }

        /// The two things the window's toolbar carries about the review inside it: which state its
        /// pull request is in, and how far through it the reviewer is. Asked here because the
        /// toolbar belongs to the window rather than to the review.
        public var pullRequestBadge: PullRequestFacts.State? { review?.pullRequestBadge }

        /// The third thing the window's toolbar carries about the review inside it (see
        /// `pullRequestBadge`): the pull request's own verdict.
        public var reviewDecision: ReviewDecisionContent? { review?.reviewDecisionBadge }

        /// Kept in a working tree too, where the badge beside it is not: marks are what every
        /// review has (*Marks and progress*).
        public var reviewProgress: ReviewProgressContent? { review?.progress }

        /// Whether this window holds a review whose Xcode project can be named. A pull request's
        /// files are on the host, so there is nothing here for Xcode to open at all.
        public var canChooseXcodeProject: Bool { review?.isPullRequest == false }

        /// The tour's last step, resolved for the toolbar badge the same way every other anchor
        /// is: a value the state hands the view, never a condition the view works out itself.
        var pullRequestInfoTip: PullRequestInfoTip? {
            review?.tourAnchor == .pullRequestInfo ? PullRequestInfoTip() : nil
        }
    }

    public enum Action {
        /// This window came in front of the reviewer — the app activated with it key, another
        /// window handed key status over, or it just appeared. Per window and never process-wide:
        /// a global activation listener kept firing in closed windows' scenes, which silently
        /// claimed the clipboard look for a card nowhere (issue #101).
        case windowBecameKey
        /// ⌘R, from the keyboard or the menu (issue #56). It means "ask again, now" for whichever
        /// surface is in front — which is the half of activation it shares, and all of it.
        case refreshRequested
        /// This window went away, so whatever it was reviewing is no longer on screen. Without it
        /// the count would keep the offer for that pull request suppressed for the session.
        case windowClosed
        /// The window appeared: from here on it listens for tool calls from Claude Code, for the
        /// review it shows.
        case task
        /// A tool call the server routed to this window.
        case mcpRequested(MCPRequest)
        case launch(LaunchFeature.Action)
        case review(ReviewFeature.Action)
    }

    @Dependency(\.workingTreeGrants) var workingTreeGrants
    @Dependency(\.guidedTour) var guidedTour
    @Dependency(\.mcpBridge) var mcpBridge

    private enum CancelID { case bridge }

    public init() {}

    public var body: some ReducerOf<Self> {
        Scope(state: \.launch, action: \.launch) {
            LaunchFeature()
        }
        Reduce { state, action in
            switch action {
            case .windowBecameKey:
                // Skipped while a text surface of the review holds the keyboard: a card over a
                // half-typed comment is an offer nobody asked for. The next activation asks again.
                guard state.review?.hasHandedOverKeyboard != true else {
                    // The once-per-process full sweep still has to reach the session that opened
                    // straight into a review and never shows a chooser at all (issue #89).
                    return .merge(reread(state), .send(.launch(.fullSweepRequested)))
                }
                return .merge(
                    reread(state),
                    .send(.launch(.clipboardLookRequested)),
                    .send(.launch(.fullSweepRequested))
                )

            case .refreshRequested:
                // ⌘R deliberately never looks at the clipboard: it means *ask this surface
                // again*, not *offer me something else* (issue #56).
                guard state.review != nil else { return .send(.launch(.chooserAppeared)) }
                return .send(.review(.refreshRequested))

            case .windowClosed:
                // A closed window's scene can linger (issue #101), and a lingering one must not
                // answer for a review it no longer shows.
                let stopListening: Effect<Action> = .cancel(id: CancelID.bridge)
                guard let review = state.review?.review else { return stopListening }
                state.$reviewsOnScreen.withLock { $0.release(review) }
                return stopListening

            case .task:
                return listen(showing: state.review?.review)

            case let .mcpRequested(request):
                switch request.call {
                case .open:
                    // Only a window on the chooser takes a pull request; one that holds a review is not
                    // taken over, exactly as an external open leaves it alone (issue #131).
                    guard state.review == nil, case let .pullRequest(locator) = request.review else {
                        return .run { _ in request.answer(.refused("That window already shows a review.")) }
                    }
                    return .merge(
                        .send(.launch(.pullRequestOpened(locator.webURL))),
                        .run { _ in request.answer(.accepted) }
                    )

                case .openWindow:
                    state.newWindowRequests += 1
                    return .run { _ in request.answer(.accepted) }

                case .describe, .listChanges, .listComments, .addProposal, .updateProposal, .removeProposal:
                    guard state.review?.review == request.review else {
                        return .run { _ in request.answer(.refused("That window no longer shows the review.")) }
                    }
                    return .send(.review(.mcpRequested(request)))
                }

            case let .launch(.delegate(.openWorkingTree(grant, displayPath))):
                // `URL(filePath:)` here is an inert location, never a grant: `LaunchFeature` never
                // resolves one to a path either (ADR-004), so this is the same label the row was
                // always stored under, read back as a `URL` for `ReviewFeature`'s own use of it.
                let repository = URL(filePath: displayPath)
                return install(
                    .workingTree(grant),
                    displayName: repository.lastPathComponent,
                    xcodeProject: workingTreeGrants.xcodeProject(grant) ?? repository,
                    in: &state
                )

            case let .launch(.delegate(.openPullRequest(url))):
                guard let locator = PullRequestLocator(url: url) else { return .none }
                return install(
                    .pullRequest(locator),
                    displayName: locator.label,
                    xcodeProject: nil,
                    in: &state
                )

            case .launch:
                return .none

            case let .review(.delegate(.credentialRefused(url))):
                return .send(.launch(.tokenRefused(pullRequest: url)))

            case .review(.delegate(.leftForChooser)):
                guard let review = state.review?.review else { return .none }
                state.$reviewsOnScreen.withLock { $0.release(review) }
                // Cleared first, so `.ifLet`'s cancellation reaches a write still in flight
                // before the grant it depends on goes back, not after.
                state.review = nil
                // The release half of `install`'s swap: a pull request never held a scope, and `release`
                // gives back both halves of a worktree's grant in one call.
                if case let .workingTree(grant) = review {
                    workingTreeGrants.release(grant)
                }
                return listen(showing: nil)

            case .review:
                return .none
            }
        }
        .ifLet(\.review, action: \.review) {
            ReviewFeature()
        }
    }

    /// Subscribes this window to the server for the review it shows, and for the chooser with
    /// `nil`; a new subscription replaces the last, so the server never routes to a stale one.
    private func listen(showing review: ReviewRef?) -> Effect<Action> {
        .run { [mcpBridge] send in
            for await request in mcpBridge.requests(review) {
                await send(.mcpRequested(request))
            }
        }
        .cancellable(id: CancelID.bridge, cancelInFlight: true)
    }

    /// The surface in front of the reviewer, asked for its state again. The watcher runs whether or
    /// not the app is frontmost, so this only covers what macOS coalesced away while it was not.
    private func reread(_ state: State) -> Effect<Action> {
        state.review == nil ? .send(.launch(.chooserAppeared)) : .send(.review(.onTask))
    }

    /// Puts a review on screen, releasing the grant of whatever it replaces. `LaunchFeature`
    /// already holds the grant this call installs — resolving the door and installing the review
    /// are two different concerns, and this is the seam between them.
    private func install(
        _ review: ReviewRef,
        displayName: String,
        xcodeProject: URL?,
        in state: inout State
    ) -> Effect<Action> {
        let previous = state.review?.review
        // The new hold is taken before the old one goes, so the same review reopened in place
        // never dips to nothing on screen in between.
        state.$reviewsOnScreen.withLock { onScreen in
            onScreen.hold(review)
            if let previous { onScreen.release(previous) }
        }
        // A pull request never held a security scope in the first place (`WorkingTreeGrants`'s
        // own `isFileURL` guard, unchanged); `release` gives back both halves of a worktree's
        // grant in one call, so there is nothing else to give back here.
        if case let .workingTree(previousGrant) = previous {
            workingTreeGrants.release(previousGrant)
        }
        // Whichever door the reviewer took — a folder, a pull request, a recent row — the chooser's
        // step is done. Left pending, the ordered group would never reach the welcome card.
        let retireChooserStep: Effect<Action> = state.launch.tourStep == .openRepository
            ? .run { [guidedTour] _ in await guidedTour.retire(.openRepository) }
            : .none
        state.review = ReviewFeature.State(
            review: review,
            displayName: displayName,
            xcodeProject: xcodeProject,
            context: state.storedContext
        )
        return .merge(retireChooserStep, .send(.review(.onTask)), listen(showing: review))
    }
}
