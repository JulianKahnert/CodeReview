import AppKit
import ComposableArchitecture
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// Two layers mounting together (issue #155's review round): the toolbar's `PullRequestBadge` and
/// Help ▸ Keyboard Shortcuts each reach `infoToggled`/`helpToggled` directly as a pointer path,
/// never through `dispatch(for:)`'s guard — so only a guard inside those two actions themselves
/// keeps the welcome card exclusive, and only hosting the real `ReviewView` proves the production
/// view's conditionals (`store.welcomeTourStep`, `store.pullRequestInfo`, `store.isHelpVisible`)
/// agree with the reducer rather than only with each other. `CommentPopoverLoopProofUITests`
/// proves the same shape of question — how many cards are really up — for a pair whose defect
/// lived in AppKit's own display cycle; this one does not, so state answers it exactly, given
/// `ReviewView` renders each layer as a pure function of the field this suite reads (*No logic in
/// the views*).
///
/// Serialized, and every case takes its window down again, the reason every suite here that hosts
/// a real window is: only one window per process can be key.
@Suite("Tour welcome card exclusivity", .serialized)
@MainActor
struct TourWelcomeCardExclusivityProofUITests {
    @Test("Clicking the pull-request badge cannot open the info card over the welcome card", .tags(.guidedTour))
    func infoCardRefusesToOpenOverTheWelcomeCard() async {
        var state = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        state.tourStep = .welcome
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(store.pullRequestBadge != nil, "the fixture needs a badge for the click to reach")

        // The badge's own action, exactly as `PullRequestBadge`'s `onTap` sends it — not a key, so
        // `dispatch(for:)`'s early return over the welcome card never sees this at all.
        store.send(.infoToggled)
        try? await Task.sleep(for: .milliseconds(100))

        #expect(store.welcomeTourStep != nil, "the welcome card should still be the one thing up")
        #expect(store.isInfoOpen == false, "the info card must not have opened over it")
    }

    @Test("Help ▸ Keyboard Shortcuts cannot open the overlay over the welcome card", .tags(.guidedTour))
    func helpOverlayRefusesToOpenOverTheWelcomeCard() async {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        state.tourStep = .welcome
        let store = Store(initialState: state) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try? await Task.sleep(for: .milliseconds(100))

        // The menu item's own action — a menu shortcut fires ahead of the responder chain, so this
        // reaches the reducer without ever going through the keymap (ADR-008).
        store.send(.helpToggled)
        try? await Task.sleep(for: .milliseconds(100))

        #expect(store.welcomeTourStep != nil, "the welcome card should still be the one thing up")
        #expect(store.isHelpVisible == false, "the shortcuts overlay must not have opened over it")
    }

    /// Offscreen so a run flashes no window, but key: SwiftUI only mounts `TourWelcomeCard` and
    /// its siblings inside a window that is actually key. A toolbar, because `PullRequestBadge`
    /// lives in one and a bare hosting view does not (ADR-002).
    private func keyWindow(reviewing store: StoreOf<ReviewFeature>) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 1_000, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.toolbar = NSToolbar(identifier: "review")
        window.toolbarStyle = .unified
        window.contentView = NSHostingView(rootView: ReviewView(store: store).environment(\.animatesMotion, false))
        window.makeKeyAndOrderFront(nil)
        return window
    }
}
