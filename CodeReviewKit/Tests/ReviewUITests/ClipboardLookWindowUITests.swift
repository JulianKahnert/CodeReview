import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import SwiftUI
import Testing

@testable import ReviewUI

// Real windows, because the trigger under test is the window's own key status (issue #101): the
// clipboard look must fire in the key window's store and in no other — a process-wide activation
// listener kept firing in closed windows' scenes and claimed the look for a card nobody could see.
@Suite("Clipboard look windows", .serialized, .dependencies { $0.mcpBridge = .previewValue })
@MainActor
struct ClipboardLookWindowUITests {

    @Test("The clipboard look belongs to the key window, and a closed window never claims it")
    func theLookFollowsTheKeyWindow() async throws {
        let firstCopy = URL(string: "https://github.com/JulianKahnert/CodeReview/pull/105")
        let secondCopy = URL(string: "https://github.com/JulianKahnert/CodeReview/pull/99")
        let changeCount = LockIsolated(7)
        let copied = LockIsolated(firstCopy)

        let stores = withDependencies {
            $0.pasteboard.changeCount = { changeCount.value }
            $0.pasteboard.webURL = { copied.value }
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore = .noToken
            $0.reviewRequests.facts = { ReviewRequests.unanswered($0) }
            $0.date = .constant(Date(timeIntervalSince1970: 1_770_000_000))
        } operation: {
            (Store(initialState: AppFeature.State()) { AppFeature() },
             Store(initialState: AppFeature.State()) { AppFeature() })
        }

        let firstWindow = hostedWindow(for: AppView(store: stores.0))
        try await drive(turns: 10)
        makeKey(firstWindow)
        try await settle { stores.0.launch.suggestion != nil }
        #expect(stores.0.launch.suggestion?.locator.webURL == firstCopy)

        // The reviewer closes the window; the store behind it lives on (issue #101).
        firstWindow.dismiss()

        changeCount.setValue(8)
        copied.setValue(secondCopy)
        let secondWindow = hostedWindow(for: AppView(store: stores.1))
        defer { secondWindow.dismiss() }
        try await drive(turns: 10)
        makeKey(secondWindow)
        try await settle { stores.1.launch.suggestion != nil }
        #expect(
            stores.1.launch.suggestion?.locator.webURL == secondCopy,
            "the key window's store never got the offer"
        )
        // The closed window's store keeps its old offer and never claimed the new copy.
        #expect(stores.0.launch.suggestion?.locator.webURL == firstCopy)
    }

    /// Titled and offscreen, the shape `ReviewKeyboardUITests` hosts with — but **not yet key**:
    /// the trigger under test is `NSWindow.didBecomeKeyNotification`, so the test drives a few
    /// turns first for the subscription to install, then makes the window key itself.
    private func hostedWindow(for view: some View) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 900, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: view)
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    /// A test-runner process is never the active application, and AppKit only posts
    /// `didBecomeKeyNotification` in one — so the test posts what production AppKit would,
    /// the way the keyboard suite synthesizes the key events a person would type.
    private func makeKey(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    }

    private func drive(turns: Int) async throws {
        for _ in 0..<turns {
            turnRunLoop()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Waits for `condition`, driving SwiftUI in between — `AppWindowUITests`' loop: turns rather
    /// than seconds, because load decides how long a turn takes but not how many are needed.
    private func settle(
        within turns: Int = 200,
        sourceLocation: SourceLocation = #_sourceLocation,
        until condition: @MainActor () -> Bool
    ) async throws {
        for _ in 0..<turns where !condition() {
            turnRunLoop()
            try await Task.sleep(for: .milliseconds(5))
        }
        if condition() { return }
        Issue.record("The view never reached the expected state within \(turns) turns.", sourceLocation: sourceLocation)
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context.
    private func turnRunLoop() {
        CFRunLoopRunInMode(.defaultMode, 0.005, true)
    }
}
