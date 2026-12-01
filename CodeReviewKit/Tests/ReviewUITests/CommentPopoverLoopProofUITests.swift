import AppKit
import ComposableArchitecture
import ObjectiveC
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// The crash pinned in a real window (issue #157): a line's own card and the pane's fallback card
/// both mounted, and the two composers claimed the keyboard back from each other until AppKit's
/// "Update Constraints in Window" guard threw an uncatchable `NSException`. Neither a `TestStore`
/// (no window) nor a snapshot (`cacheDisplay` on a detached hosting view) reaches AppKit's display
/// cycle, so this suite hosts the real `ReviewView`, the shape `HunkEditorFocusProofUITests` uses.
///
/// How many cards are on screen is what each case asserts, because that is the defect itself;
/// `LoopGuard` is the net under it, turning a runaway into a failure rather than an aborted run.
///
/// Serialized for the same reason every suite here that hosts a real window is: each case builds
/// and tears down a real `NSWindow`, and only one can be key at a time — and here, additionally,
/// because `LoopGuard` swizzles a method on the `NSWindow` class itself for the run's duration.
@Suite("Comment popover loop", .serialized)
@MainActor
struct CommentPopoverLoopProofUITests {
    /// An ordinary file with a hunk and no comments yet, so the composer opens a fresh thread.
    private static let uncommentedPath = "README.md"
    /// Carries `PRRT_published`, an already-open thread to reply into (`DemoRepository`).
    private static let commentedPath = "Sources/CodeReviewKit/Clients/GitHubAPI.swift"

    @Test("i opens a new comment on a line without looping the window", .tags(.commentComposer))
    func openingANewCommentDoesNotLoop() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.pullRequest)
        } operation: {
            Store(initialState: pullRequest(reviewing: [tall("a.swift", lines: 200)])) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store, toolbar: true)
        defer { window.dismiss() }
        let diff = try #require(await laidOutDiff(in: window))
        try #require(await settles { store.diff.highlightedHunkID != nil })
        // A reviewer scrolled in before opening a comment: `pinnedToLeadingEdge()` then has a
        // non-zero offset to apply, rather than the resting zero every case would otherwise share.
        diff.contentView.scroll(to: NSPoint(x: 0, y: 400))
        diff.reflectScrolledClipView(diff.contentView)
        try #require(await settles { diff.contentView.bounds.origin.y > 0 })

        LoopGuard.arm(sourceLocation: #_sourceLocation)
        defer { LoopGuard.disarm() }
        store.press(.i)
        await settleAfterOpening(store)

        #expect(store.diff.comments?.hasDraft == true, "the composer never opened")
        let cards = presentedPopovers()
        #expect(cards <= 1, "one resolved anchor, one card — saw \(cards)")
    }

    @Test("t opens a whole-file comment without looping the window", .tags(.commentComposer))
    func openingAWholeFileCommentDoesNotLoop() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.pullRequest)
        } operation: {
            Store(initialState: .loaded(.pullRequest, focus: .fileList, selecting: Self.uncommentedPath)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store, toolbar: true)
        defer { window.dismiss() }
        try #require(await settles { store.selectedFileID == Self.uncommentedPath })

        LoopGuard.arm(sourceLocation: #_sourceLocation)
        defer { LoopGuard.disarm() }
        store.press(.t)
        await settleAfterOpening(store)

        #expect(store.diff.comments?.hasDraft == true, "the composer never opened")
        let cards = presentedPopovers()
        #expect(cards <= 1, "one resolved anchor, one card — saw \(cards)")
    }

    @Test("Replying over an already-open thread does not loop the window", .tags(.commentComposer))
    func replyingOverAnOpenThreadDoesNotLoop() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.pullRequest)
        } operation: {
            Store(initialState: .loaded(.pullRequest, focus: .diff, selecting: Self.commentedPath)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store, toolbar: true)
        defer { window.dismiss() }
        store.press(.c)
        try #require(await settles { store.diff.comments?.selection != nil })

        LoopGuard.arm(sourceLocation: #_sourceLocation)
        defer { LoopGuard.disarm() }
        store.press(.i)
        await settleAfterOpening(store)

        #expect(store.diff.comments?.hasDraft == true, "the reply never opened")
        let cards = presentedPopovers()
        #expect(cards <= 1, "one resolved anchor, one card — saw \(cards)")
    }

    // MARK: - Breaking the loop instead of catching its exception

    /// AppKit's own guard raises an `NSGenericException`, which Swift cannot catch, so an
    /// unguarded reproduction aborts the whole test process rather than failing one case — and
    /// the crash report pins the throw to `-[NSWindow(NSConstraintBasedLayoutInternal)
    /// layoutIfNeeded]` on whichever window loses the race, which is not reliably the one this
    /// suite creates and could subclass. So the swap runs on the `NSWindow` class itself, for
    /// every window in the process, for exactly the span this guards.
    ///
    /// Counted per runloop turn, reset when the loop goes idle: the runaway re-enters layout
    /// without ever reaching `beforeWaiting`, so a burst inside one turn is the signal and the
    /// handful a settled window spreads over many turns is not.
    private enum LoopGuard {
        private static let selector = #selector(NSWindow.layoutIfNeeded)
        /// A settled open costs about twenty passes in the turn the card arrives; a runaway is
        /// unbounded, so anything past this is the loop rather than an expensive layout.
        private static let passLimit = 40
        nonisolated(unsafe) private static var originalImplementation: IMP?
        nonisolated(unsafe) private static var passes = 0
        nonisolated(unsafe) private static var peak = 0
        nonisolated(unsafe) private static var idleObserver: CFRunLoopObserver?
        nonisolated(unsafe) private static var sourceLocation: SourceLocation?

        static func arm(sourceLocation: SourceLocation) {
            passes = 0
            peak = 0
            Self.sourceLocation = sourceLocation
            observeIdle()
            guard originalImplementation == nil, let method = class_getInstanceMethod(NSWindow.self, selector) else {
                return
            }
            originalImplementation = method_getImplementation(method)
            let guarded: @convention(block) (NSWindow) -> Void = { window in
                passes += 1
                peak = max(peak, passes)
                guard passes <= passLimit else {
                    return
                }
                guard let originalImplementation else { return }
                let original = unsafeBitCast(
                    originalImplementation,
                    to: (@convention(c) (NSWindow, Selector) -> Void).self
                )
                original(window, selector)
            }
            method_setImplementation(method, imp_implementationWithBlock(guarded))
        }

        static func disarm() {
            if peak > passLimit, let sourceLocation {
                Issue.record(
                    """
                    AppKit's Update Constraints in Window guard: \(peak) layoutIfNeeded() \
                    passes in one runloop turn, far past a settled window's few
                    """,
                    sourceLocation: sourceLocation
                )
            }
            Self.sourceLocation = nil
            if let idleObserver {
                CFRunLoopRemoveObserver(CFRunLoopGetMain(), idleObserver, .commonModes)
                Self.idleObserver = nil
            }
            guard let originalImplementation, let method = class_getInstanceMethod(NSWindow.self, selector) else {
                return
            }
            method_setImplementation(method, originalImplementation)
            Self.originalImplementation = nil
        }

        /// The turn boundary: a runaway never lets the loop reach `beforeWaiting`, so anything
        /// still counted when it does belongs to a window that settled.
        private static func observeIdle() {
            guard idleObserver == nil else { return }
            idleObserver = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
                passes = 0
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), idleObserver, .commonModes)
        }
    }

    // MARK: - Reaching into the window

    /// Polls rather than sleeping a fixed spell, and turns the run loop as well: the composer's
    /// card appears in AppKit's display pass, which a cooperative sleep alone never reaches.
    private func settles(within turns: Int = 120, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<turns where !condition() {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(15))
        }
        return condition()
    }

    /// Waits for the composer to open, then keeps turning the loop for as long again: the crash
    /// report's own ping-pong runs ~150 ms after the card appears, driven by the popover's system
    /// animation rather than by anything this app's `store` reports, so there is no state to poll
    /// for once `hasDraft` is true — only time to give the loop, if it is still there, to run.
    private func settleAfterOpening(_ store: StoreOf<ReviewFeature>) async {
        _ = await settles { store.diff.comments?.hasDraft == true }
        for _ in 0..<60 {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context, and
    /// the display-cycle loop this suite is about lands there, not in a cooperative sleep.
    private func turnRunLoop() {
        CFRunLoopRunInMode(.defaultMode, 0.005, true)
    }

    /// How many cards the pane has on screen. The state resolves one anchor row, so a second
    /// popover means two composers claiming the keyboard from each other — the loop this suite
    /// exists for, and a far sharper signal than the pass count `LoopGuard` falls back on.
    private func presentedPopovers() -> Int {
        NSApplication.shared.windows.filter { $0.isVisible && $0.className.contains("Popover") }.count
    }

    /// The diff pane's scroll view — the wider of the two — once SwiftUI has given it a size, the
    /// shape `ReviewKeyboardUITests` uses.
    private func laidOutDiff(in window: NSWindow) async -> NSScrollView? {
        var diff: NSScrollView?
        _ = await settles {
            guard let widest = scrollViews(in: window).max(by: { $0.frame.width < $1.frame.width }),
                  widest.documentView.map({ $0.bounds.height > 0 }) == true,
                  widest.contentView.bounds.height > 0
            else { return false }
            diff = widest
            return true
        }
        return diff
    }

    private func scrollViews(in window: NSWindow) -> [NSScrollView] {
        func collect(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect) ?? []
    }

    /// Offscreen so a run flashes no window, but key: SwiftUI's focus engine only moves in a key
    /// window. `toolbar` is what the app's own window carries and a bare hosting view does not
    /// (ADR-002).
    private func keyWindow(hosting view: some View, toolbar hasToolbar: Bool = false) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 1_000, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        if hasToolbar {
            window.toolbar = NSToolbar(identifier: "review")
            window.toolbarStyle = .unified
        }
        window.contentView = NSHostingView(rootView: view)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    @MainActor
    private func keyWindow(reviewing store: StoreOf<ReviewFeature>, toolbar hasToolbar: Bool = false) -> NSWindow {
        keyWindow(hosting: ReviewView(store: store).environment(\.animatesMotion, false), toolbar: hasToolbar)
    }
}
