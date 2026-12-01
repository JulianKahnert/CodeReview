import AppKit
import ComposableArchitecture
import SwiftUI
import TipKit

public struct AppView: View {
    @Bindable var store: StoreOf<AppFeature>
    @Environment(\.colorScheme) private var colorScheme
    /// The window behind this view, so key status can be read from AppKit itself: the SwiftUI
    /// mirrors of it never leave `.inactive` under the test runner, whose process is never the
    /// active application.
    @State private var window: NSWindow?
    /// The guided tour's own sequence, owned per window: `TipGroup(.ordered)` guarantees one tip
    /// on screen at a time and remembers how far the tour got, across launches and windows —
    /// TipKit's datastore is process-wide even though this group is per window (see *Edge cases*
    /// in the issue this shipped in).
    @State private var tour = TipGroup(.ordered) {
        OpenRepositoryTip()
        WelcomeTip()
        FileModeTip()
        HunkModeTip()
        LineModeTip()
        PullRequestInfoTip()
    }
    @Shared(.appStorage(SettingsFeature.reviewTextSizeKey)) private var reviewTextSize = ReviewTextSize.standard

    public init(store: StoreOf<AppFeature>) {
        self.store = store
    }

    /// The chooser, the cards and the flag the review reads, all from the one scoped store: read
    /// through the parent instead, a card going up is a change this view does not observe.
    private var launchStore: StoreOf<LaunchFeature> {
        store.scope(state: \.launch, action: \.launch)
    }

    public var body: some View {
        Group {
            if let reviewStore = store.scope(state: \.review, action: \.review) {
                ReviewView(store: reviewStore)
                    // Written around the review rather than around the overlay below, so the card
                    // that is up is not told it is under itself.
                    .environment(\.isUnderACard, launchStore.hasCardUp)
            } else {
                LaunchView(store: launchStore)
            }
        }
        // What keeps the process-wide count of open reviews honest: a window that went without
        // saying so would suppress the clipboard offer for its pull request for the session.
        .onDisappear { store.send(.windowClosed) }
        .task { await store.send(.task).finish() }
        // Per window and only while key, never a process-wide activation listener: a global one
        // kept firing in closed windows' scenes, which silently claimed the clipboard look for a
        // card nobody could see (issue #101). Key status is also what puts the card where the
        // reviewer is looking, and a window that just appeared key — ⌘N included — counts.
        .background(WindowReader(window: $window))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window, (note.object as? NSWindow) === window else { return }
            store.send(.windowBecameKey)
        }
        // The reader can arrive after the window was already made key, which posts nothing more.
        .onChange(of: window) { _, window in
            guard window?.isKeyWindow == true else { return }
            store.send(.windowBecameKey)
        }
        .overlay {
            LaunchOverlays(store: launchStore)
        }
        // Reports the group's cursor back into the reducer as a `TourStep`, the same shape a key
        // press is reported: the group's cursor is the view's to observe, the step's meaning is
        // the reducer's. `initial: true`, or the chooser never learns the step it opens on.
        .onChange(of: currentTourStep, initial: true) { _, step in
            reportTourStep(step)
        }
        // TipKit resolves the group's cursor whether or not a review is open, so the chooser can
        // already hold the answer by the time one installs — and installing is not itself a
        // change in the cursor, which is the only thing the `onChange` above watches. This is
        // what re-reports it at that moment, and at the first appearance too (`--pr`'s review
        // installs after launch, on whichever window claims it).
        .onChange(of: store.review == nil, initial: true) { _, hasNoReview in
            guard !hasNoReview else { return }
            reportTourStep(currentTourStep)
        }
        // The window's own toolbar, declared here rather than in the app shell: what it says is
        // the review's, and its colours are the theme's — which the shell cannot reach.
        .toolbar {
            if let state = store.pullRequestBadge {
                ToolbarItem(placement: .navigation) {
                    // The badge is the door to the card: one
                    // affordance for one thing, and this one also says where the review stands.
                    PullRequestBadge(state: state) { store.send(.review(.infoToggled)) }
                        .popoverTip(store.pullRequestInfoTip, arrowEdge: .bottom)
                }
            }
            if let progress = store.reviewProgress {
                // Nothing here is pressable, so it drops the glass a control would keep.
                ToolbarItem(placement: .primaryAction) {
                    ReviewProgress(content: progress)
                }
                .sharedBackgroundVisibility(.hidden)
            }
            if let decision = store.reviewDecision {
                // Its own item rather than inside the progress: the glyph's first reading is the
                // spinner of a first read, when there is no progress to hang it on yet.
                ToolbarItem(placement: .primaryAction) {
                    ReviewDecisionBadge(content: decision)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        // The chooser has no toolbar content, and an empty bar with its own fill reads as the
        // old titlebar next to the review's glass.
        .toolbarBackgroundVisibility(store.review == nil ? .hidden : .automatic, for: .windowToolbar)
        // The app's one theme injection, applied over the toolbar as well: toolbar content is
        // not inside the body it hangs on, so an injection below it would never reach.
        .environment(\.theme, .resolved(for: colorScheme))
        // `ResolvedPaneTheme` is what actually resolves it, in the file list and the diff pane.
        .environment(\.reviewTextSize, reviewTextSize)
        .modifier(ResolvedMotion())
    }

    /// The tour's own cursor, read back into a value the reducer understands — `nil` once every
    /// step has retired, the way `tour.currentTip` itself goes `nil`.
    private var currentTourStep: TourStep? {
        (tour.currentTip as? any TourTip).map { Swift.type(of: $0).step }
    }

    /// Both halves of the tour get the cursor: the chooser anchors the first step, the review the
    /// other five. `AppFeature`'s `.ifLet` would drop the review's half while none is installed.
    private func reportTourStep(_ step: TourStep?) {
        store.send(.launch(.tourStepChanged(step)))
        guard store.review != nil else { return }
        store.send(.review(.tourStepChanged(step)))
    }
}

#if DEBUG
#Preview("No repository") {
    AppView(store: Store(initialState: AppFeature.State()) { AppFeature() })
        .frame(width: 600, height: 400)
}
#endif
