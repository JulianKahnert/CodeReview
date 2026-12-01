import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// The prompt opens over a live review now (ADR-012), and the review takes the keyboard back on
/// every loss — so whether the field can be typed into at all is a claim only a real
/// window can settle, exactly as `HunkEditorFocusProofUITests` settles the editor's.
///
/// Serialized for that suite's reason: each case builds and tears down a real `NSWindow`, and only
/// one window per process can be key.
@Suite("Token prompt focus", .serialized, .dependencies { $0.mcpBridge = .previewValue })
@MainActor
struct TokenPromptFocusProofUITests {
    @Test("The prompt's field takes the keyboard from the review behind it", .tags(.tokenReplacement))
    func theFieldTakesTheKeyboardFromTheReview() async throws {
        let store = appStore()
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }
        try await raiseThePrompt(over: window, store: store)

        // Who holds the keyboard, and then what a keystroke does with it: first responder alone
        // would pass a field that is focused and still never sees a character.
        #expect(
            await settles { window.firstResponder is NSTextView },
            "first responder is \(describe(window.firstResponder))"
        )
        press("g", code: 5, on: window)
        #expect(
            await settles { store.launch.tokenPrompt?.token == "g" },
            "the field never took the keystroke — first responder is \(describe(window.firstResponder))"
        )
    }

    @Test("Esc leaves the prompt, not the pane behind it", .tags(.tokenReplacement))
    func escapeCancelsThePromptRatherThanTheReview() async throws {
        let store = appStore()
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }
        try await raiseThePrompt(over: window, store: store)
        press("g", code: 5, on: window)
        try #require(await settles { store.launch.tokenPrompt?.token == "g" })

        pressEscape(on: window)

        #expect(await settles { store.launch.tokenPrompt == nil }, "Esc left the prompt up")
        // The press was the prompt's, so the pane underneath is the one it was left on: `Esc` on
        // the diff would have unwound it to the file list.
        #expect(store.review?.focus == .diff)
        // And the handback: a review left deaf behind a cancelled card is the same bug one layer
        // on. One press, because `j` walks on with every one of them.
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

    @Test("A prompt raised after a cancelled one is typable too", .tags(.tokenReplacement))
    func aSecondPromptTakesTheKeyboardAgain() async throws {
        let store = appStore()
        let window = keyWindow(hosting: AppView(store: store))
        defer { window.dismiss() }
        try await raiseThePrompt(over: window, store: store)
        pressEscape(on: window)
        try #require(await settles { store.launch.tokenPrompt == nil })

        try await raiseThePrompt(over: window, store: store)

        press("g", code: 5, on: window)
        #expect(
            await settles { store.launch.tokenPrompt?.token == "g" },
            "the second card took no keystroke — first responder is \(describe(window.firstResponder))"
        )
    }

    // MARK: - Raising it over a review

    /// A review holding the keyboard, and the credential prompt over it — raised the way a refused
    /// pull request raises it, which is the one route to this state (`AppFeatureTests` drives the
    /// delegate that sends it).
    private func raiseThePrompt(
        over window: NSWindow,
        store: StoreOf<AppFeature>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        // The review has to hold the keyboard first, or the prompt would be taking it from nobody
        // and the case would prove nothing. `l` is the handshake `ReviewKeyboardUITests` uses, and
        // it is pressed only while the review has not answered one — a second one descends further.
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
        store.send(.launch(.tokenRefused(pullRequest: DemoRepository.pullRequestURL)))
        // Rendered, not merely in the state: the card claims the keyboard as it appears, and a
        // press sent before that would be answered by the review it has not covered yet.
        try #require(await settles { store.launch.tokenPrompt != nil }, sourceLocation: sourceLocation)
        try #require(
            await settles { window.firstResponder is NSTextView },
            "the card never took the keyboard — first responder is \(describe(window.firstResponder))",
            sourceLocation: sourceLocation
        )
        // The card's one effect, landed: dismissing while `gh` is still being probed for would let
        // its answer arrive at a prompt that is already gone.
        try #require(
            await settles { store.launch.tokenPrompt?.canUseGitHubCLI == true },
            sourceLocation: sourceLocation
        )
    }

    /// A window that is already reviewing, which is the state this prompt is new to: the whole
    /// composition, so the overlay is raised over the review exactly as the app raises it.
    private func appStore() -> StoreOf<AppFeature> {
        emptyTheChooser()
        return withDependencies {
            $0.reviewAdapter = .quiet
            $0.gitHubCLI.probe = { true }
            $0.date = .constant(openedAt)
        } operation: {
            Store(initialState: AppFeature.State(review: .loaded(.mixedChanges))) { AppFeature() }
        }
    }

    // MARK: - Reaching the window

    /// Straight to the first responder, which is where a typed character lands: who that is, is the
    /// whole of what these cases are about.
    private func press(_ characters: String, code: UInt16, on window: NSWindow) {
        guard let event = keyEvent(characters, code: code, on: window) else { return }
        makeKeyIfNeeded(window)
        window.sendEvent(event)
    }

    /// Through the key-equivalent pass, which is where a `.cancelAction` button answers — the pass
    /// `NSApplication` runs ahead of `keyDown:` (ADR-010).
    private func pressEscape(on window: NSWindow) {
        guard let event = keyEvent("\u{1B}", code: 53, on: window) else { return }
        makeKeyIfNeeded(window)
        NSApp.sendEvent(event)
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
    /// cooperative sleep alone never reaches. Turns rather than seconds, because the load a full
    /// run puts on the main actor decides how long a turn takes but not how many are needed.
    private func settles(within turns: Int = 200, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<turns where !condition() {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context, and
    /// focus lands in AppKit's display pass, which a cooperative sleep never reaches.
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
