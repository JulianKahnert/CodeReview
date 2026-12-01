import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Models
import SwiftUI
import Testing
import TestSupport

@testable import ReviewUI

/// The offer's two keys, over a live review that holds the keyboard and answers `↩` and
/// `Esc` itself. A key equivalent is consulted ahead of the responder chain, and whether that is
/// really so is a claim only a real window can settle — the shape `TokenPromptFocusProofUITests` set.
///
/// Serialized for that suite's reason: each case builds and tears down a real `NSWindow`, and only
/// one window per process can be key.
@Suite("Pull request suggestion focus", .serialized, .dependencies { $0.mcpBridge = .previewValue })
@MainActor
struct PullRequestSuggestionFocusProofUITests {
    @Test("Return alone opens the offered review, over a review holding the keyboard",
          .tags(.clipboardSuggestion))
    func returnOpensTheOfferedReview() async throws {
        let locator = try gitHubLocator()
        let pullRequest = locator.webURL
        let store = appStore(offering: pullRequest)
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }
        try await raiseTheOffer(over: window, store: store)
        let hunk = try #require(store.review?.diff.highlightedHunkID)

        #expect(pressKeyEquivalent("\r", code: 36, on: window), "no key equivalent answered Return")

        #expect(await settles { store.launch.suggestion == nil }, "Return left the card up")
        // The review is the pull request now: had `↩` reached the diff underneath instead, the
        // hunk would have folded and the card would still be standing.
        #expect(
            await settles { store.review?.review == .pullRequest(locator) },
            "Return folded the hunk instead of opening the offer — the hunk was \(hunk)"
        )
    }

    @Test("Esc dismisses the offer and leaves the review exactly where it was",
          .tags(.clipboardSuggestion))
    func escapeDismissesTheOfferRatherThanTheReview() async throws {
        let locator = try gitHubLocator()
        let pullRequest = locator.webURL
        let store = appStore(offering: pullRequest)
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }
        try await raiseTheOffer(over: window, store: store)

        #expect(pressKeyEquivalent("\u{1B}", code: 53, on: window), "no key equivalent answered Esc")

        #expect(await settles { store.launch.suggestion == nil }, "Esc left the card up")
        // The press was the card's: `Esc` on the diff would have unwound it to the file list.
        #expect(store.review?.focus == .diff)
        #expect(store.review?.review != .pullRequest(locator))
        // And the handback: a review left deaf behind a cancelled card is the same bug one layer
        // on.
        let hunk = try #require(store.review?.diff.highlightedHunkID)
        for _ in 0..<50 where store.review?.diff.highlightedHunkID == hunk {
            press("j", code: 38, on: window)
            turnRunLoop()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(
            store.review?.diff.highlightedHunkID != hunk,
            "the review answered no key after the card went — first responder is \(describe(window.firstResponder))"
        )
    }

    /// The deaf flavour of confirming: over the chooser, the list holds the window's first
    /// responder, and opening tears the list down. A chooser *row* resigns before it opens
    /// — the card's confirm has to make the same move, or the review installs with
    /// the claim already lost and answers no key until the window is reopened.
    @Test("Return over the chooser leaves the opened review answering keys",
          .tags(.clipboardSuggestion, .keyboardReclaim))
    func confirmingOverTheChooserHandsTheReviewTheKeyboard() async throws {
        let pullRequest = try gitHubLocator().webURL
        emptyTheChooser(with: [recorded(URL(filePath: "/demo/recent", directoryHint: .isDirectory))])
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.pasteboard.changeCount = { 7 }
            $0.pasteboard.webURL = { pullRequest }
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.facts = { ReviewRequests.unanswered($0) }
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        } operation: {
            Store(initialState: AppFeature.State()) { AppFeature() }
        }
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }

        // The list is what holds the keyboard on the chooser, exactly as a reviewer left it.
        var table: NSTableView?
        _ = await settles {
            table = tableViews(in: window).first
            return table != nil
        }
        let list = try #require(table, "the chooser's list never appeared")
        window.makeFirstResponder(list)
        try #require(await settles { window.firstResponder is NSTableView })

        store.send(.windowBecameKey)
        try #require(await settles { store.launch.suggestion != nil }, "the offer never rose")
        turnRunLoop()

        #expect(pressKeyEquivalent("\r", code: 36, on: window), "no key equivalent answered Return")
        try #require(
            await settles { store.review?.files.isEmpty == false },
            "the offer never opened a review"
        )

        for _ in 0..<50 where store.review?.selectedFileID != "README.md" {
            press("j", code: 38, on: window)
            turnRunLoop()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(
            store.review?.selectedFileID == "README.md",
            "the review answered no key — first responder is \(describe(window.firstResponder))"
        )
    }

    /// The split view's tables, walked the way `ReviewKeyboardUITests` walks them.
    private func tableViews(in window: NSWindow) -> [NSTableView] {
        func collect(_ view: NSView) -> [NSTableView] {
            (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect) ?? []
    }

    // MARK: - Raising it over a review

    /// A review holding the keyboard, and the offer over it — through the reducer's own look, so
    /// the card is raised exactly as an activation raises it.
    private func raiseTheOffer(
        over window: NSWindow,
        store: StoreOf<AppFeature>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        // The review has to hold the keyboard first, or the card would be taking it from nobody.
        // `l` is the handshake `ReviewKeyboardUITests` uses, pressed only while the review has not
        // answered one — a second one descends further.
        for _ in 0..<50 where store.review?.focus != .diff {
            press("l", code: 37, on: window)
            turnRunLoop()
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(
            store.review?.focus == .diff,
            "the review never took the keyboard — first responder is \(describe(window.firstResponder))",
            sourceLocation: sourceLocation
        )
        store.send(.windowBecameKey)
        // Rendered, not merely in the state: a press sent before the card is on screen would be
        // answered by the review it has not covered yet.
        try #require(await settles { store.launch.suggestion != nil }, sourceLocation: sourceLocation)
        turnRunLoop()
    }

    /// A window already reviewing, with `pullRequest` waiting on the clipboard — the whole
    /// composition, so the card is raised over the review exactly as the app raises it.
    private func appStore(offering pullRequest: URL) -> StoreOf<AppFeature> {
        emptyTheChooser()
        return withDependencies {
            $0.reviewAdapter = .quiet
            $0.pasteboard.changeCount = { 7 }
            $0.pasteboard.webURL = { pullRequest }
            $0.reviewRequests.facts = { ReviewRequests.unanswered($0) }
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        } operation: {
            Store(initialState: AppFeature.State(review: .loaded(.mixedChanges))) { AppFeature() }
        }
    }

    // MARK: - Reaching the window

    /// Straight to the first responder, which is where a typed character lands.
    private func press(_ characters: String, code: UInt16, on window: NSWindow) {
        guard let event = keyEvent(characters, code: code, on: window) else { return }
        makeKeyIfNeeded(window)
        window.sendEvent(event)
    }

    /// Through the key-equivalent pass, which is where a `.defaultAction` or `.cancelAction`
    /// button answers — the pass AppKit runs *ahead of* `keyDown:`, and so ahead of the review's
    /// own `onKeyPress`. `sendEvent` alone skips it (the shape `ReviewKeyboardUITests` uses).
    @discardableResult
    private func pressKeyEquivalent(_ characters: String, code: UInt16, on window: NSWindow) -> Bool {
        guard let event = keyEvent(characters, code: code, on: window) else { return false }
        makeKeyIfNeeded(window)
        return window.performKeyEquivalent(with: event)
    }

    /// Re-asserted before every send: `.serialized` orders a suite against itself, not against the
    /// other suites that host a window, and SwiftUI's focus engine only moves in the key window.
    private func makeKeyIfNeeded(_ window: NSWindow) {
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func keyEvent(_ characters: String, code: UInt16, on window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: code
        )
    }

    /// Read only when an expectation fails: a responder prints as an address alone, which says
    /// nothing about which view walked off with the keyboard.
    private func describe(_ responder: NSResponder?) -> String {
        guard let responder else { return "nil" }
        return "\(type(of: responder))(\(ObjectIdentifier(responder)))"
    }

    /// Turns the run loop as well as sleeping: focus moves in AppKit's display pass, which a
    /// cooperative sleep alone never reaches.
    private func settles(within turns: Int = 200, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<turns where !condition() {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context.
    private func turnRunLoop() {
        CFRunLoopRunInMode(.defaultMode, 0.005, true)
    }

    /// Offscreen so a run flashes no window, but key: SwiftUI's focus engine only moves in a key
    /// window.
    private func keyWindow(hosting view: some View) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 1_000, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: view)
        window.makeKeyAndOrderFront(nil)
        return window
    }
}
