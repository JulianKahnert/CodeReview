import AppKit
import ComposableArchitecture
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// A selection is `AppKitTextInteractionView`, the pane's only `copy:` responder; reclaiming
/// first responder from it breaks Edit ▸ Copy (issue #191). Serialized: each case owns a real window.
@Suite("Copy selection focus proof", .serialized)
@MainActor
struct CopySelectionFocusProofUITests {
    @Test("A selection in the hunk body keeps first responder and is copyable", .tags(.codeCopy))
    func selectionKeepsFirstResponderAndIsCopyable() async throws {
        let store = Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let text = try await selectAllInHunkBody(in: window)

        #expect(window.firstResponder === text)
        // What the menu's Copy item enables on: a target down the chain that answers `copy:`.
        #expect(copyTarget(from: window.firstResponder) != nil)
    }

    @Test("The review keys still work while the selection holds", .tags(.codeCopy))
    func reviewKeysStillWorkWhileTheSelectionHolds() async throws {
        let store = Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        _ = try await selectAllInHunkBody(in: window, settling: 20)

        let before = store.diff.highlightedHunkID
        press("j", keyCode: 38, on: window)
        _ = await settles { store.diff.highlightedHunkID != before }

        #expect(store.diff.highlightedHunkID != before)
    }

    @Test("A selection is undisturbed by another window opening", .tags(.codeCopy))
    func selectionIsUndisturbedByAnotherWindowOpening() async throws {
        let store = Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        let text = try await selectAllInHunkBody(in: window, settling: 20)

        // Exercises a second window coexisting, not `windowActivity`'s re-key path — that never
        // fires under `swift test` in this sandbox, so that guard placement is unverified by any test.
        let other = keyWindow(hosting: EmptyView())
        defer { other.dismiss() }
        await settle(turns: 30)

        window.makeKeyAndOrderFront(nil)
        await settle(turns: 30)

        #expect(window.firstResponder === text)
    }

    @Test("The keyboard comes back after a selection's file is replaced", .tags(.codeCopy))
    func theKeyboardComesBackAfterASelectionsFileIsReplaced() async throws {
        let store = Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        let text = try await selectAllInHunkBody(in: window, settling: 20)

        // Escape, pick the next file, descend into it: the selection's own view is torn down
        // and rebuilt mid-sequence while `hasKeyboard` never flips (issue #191, critical finding).
        press("\u{1B}", keyCode: 53, on: window)
        press("j", keyCode: 38, on: window)
        press("l", keyCode: 37, on: window)
        _ = await settles { store.focus == .diff }
        try #require(store.focus == .diff, "the file change itself never landed")
        _ = await settles { window.firstResponder !== text }

        press("\u{1B}", keyCode: 53, on: window)
        // A generous budget: the reclaim hops through a `Task { @MainActor in }`, which queues
        // behind every other suite's own work when this one runs alongside them.
        _ = await settles(within: 400) { store.focus == .fileList }

        #expect(store.focus == .fileList, "the review never took the keyboard back after the file change")
    }

    @Test("The keyboard comes back after a click drops first responder to nil", .tags(.codeCopy))
    func theKeyboardComesBackAfterAClickDropsFirstResponderToNil() async throws {
        let store = Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        _ = try await selectAllInHunkBody(in: window, settling: 20)

        // What a hint-bar chip's click does, per `theKeyboardComesBackWithoutAWindowChange`: first
        // responder moves and nothing else about the window changes to prompt a reclaim.
        window.makeFirstResponder(nil)
        _ = await settles(within: 400) { window.firstResponder !== window }

        press("\u{1B}", keyCode: 53, on: window)
        _ = await settles(within: 400) { store.focus == .fileList }

        #expect(store.focus == .fileList, "the review never took the keyboard back after the click")
    }

    // MARK: - Making and reading a selection

    /// Claims first responder on the hunk body's text and selects all of it. `settling` defaults
    /// to the oscillation-proof margin; every other case only needs a stable starting point.
    private func selectAllInHunkBody(
        in window: NSWindow,
        settling turns: Int = 80,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> NSView {
        try #require(
            await settles { selectableText(in: window) != nil },
            "the hunk body's selectable text never appeared",
            sourceLocation: sourceLocation
        )
        let text = try #require(selectableText(in: window), sourceLocation: sourceLocation)
        window.makeFirstResponder(text)
        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: text, from: nil)
        // Unconditional: the reclaim this suite watches for runs a beat after first responder
        // matches, so exiting early would read the window before the bug could fire.
        await settle(turns: turns)
        return text
    }

    /// The one view in the pane that answers `copy:` and can hold first responder — a read-only
    /// `Text` under `.textSelection(.enabled)`, never `NSText` (the search field, the composers).
    private func selectableText(in window: NSWindow) -> NSView? {
        views(in: window).first {
            !($0 is NSText) && $0.responds(to: #selector(NSText.copy(_:))) && $0.acceptsFirstResponder
        }
    }

    private func views(in window: NSWindow) -> [NSView] {
        func collect(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect) ?? []
    }

    /// What the menu item's own lookup does: walk the chain for a target that answers the action.
    private func copyTarget(from responder: NSResponder?) -> NSResponder? {
        var current = responder
        while let candidate = current {
            if candidate.responds(to: #selector(NSText.copy(_:))) { return candidate }
            current = candidate.nextResponder
        }
        return nil
    }

    // MARK: - Driving the window

    private func press(_ character: Character, keyCode: UInt16, on window: NSWindow) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: String(character),
            charactersIgnoringModifiers: String(character),
            isARepeat: false,
            keyCode: keyCode
        ) else { return }
        window.sendEvent(event)
    }

    /// Polls rather than sleeping a fixed spell, the way every other real-window suite here does.
    private func settles(within turns: Int = 120, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<turns where !condition() {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(15))
        }
        return condition()
    }

    /// Turns the run loop a fixed number of beats, unlike `settles`: some conditions here are
    /// about what does *not* happen over that stretch, which exiting early would miss.
    private func settle(turns: Int) async {
        for _ in 0..<turns {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    private func turnRunLoop() {
        CFRunLoopRunInMode(.defaultMode, 0.005, true)
    }

    /// Offscreen so a run flashes no window, but key: `makeFirstResponder` works either way, while
    /// SwiftUI's own focus engine only moves in a key window.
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

    /// The review with its motion pinned off, the way every other real-window suite hosts it:
    /// these cases measure where first responder came to rest, and a glide would catch them mid-flight.
    private func keyWindow(reviewing store: StoreOf<ReviewFeature>) -> NSWindow {
        keyWindow(hosting: ReviewView(store: store).environment(\.animatesMotion, false))
    }
}
