import AppKit
import ComposableArchitecture
import Models
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// Whether `/` and a click both really take the keyboard from the review into the search field,
/// and `Esc`/`↩` really give it back — the one link no `TestStore` can see, driven by key events
/// sent to the window rather than `store.press`, which goes straight to the reducer and skips the
/// responder chain the spike's failures lived in (*Find a file by name*).
///
/// Serialized for their reason: each case builds and tears down a real `NSWindow`, and only one
/// window per process can be key.
@Suite("File search focus", .serialized)
@MainActor
struct FileSearchFocusProofUITests {
    @Test("/ opens the field and takes the keyboard; typed keys land in it, not in the review", .tags(.fileSearch))
    func slashTakesTheKeyboardAndSwallowsTyping() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges, focus: .fileList)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await warmUp(window, store: store)
        let selected = store.state.selectedFileID

        press("/", code: 44, on: window)
        try #require(await settles { store.fileTree.isSearching })
        try #require(
            await settles { window.firstResponder is NSTextView },
            "the field never took the keyboard — first responder is \(describe(window.firstResponder))"
        )

        press("j", code: 38, on: window)
        press("?", code: 44, on: window)
        try #require(await settles { store.fileTree.searchQuery == "j?" }, "typed keys never reached the field")

        #expect(store.state.selectedFileID == selected, "j reached the review instead of the field")
        #expect(store.state.isHelpVisible == false, "? opened the reference instead of typing into the field")
    }

    @Test("↩ hands the keyboard back to the diff column and keeps the query", .tags(.fileSearch))
    func returnGivesTheKeyboardBackAndKeepsTheQuery() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges, focus: .fileList)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await warmUp(window, store: store)
        let selected = store.state.selectedFileID

        press("/", code: 44, on: window)
        try #require(await settles { window.firstResponder is NSTextView })
        // "d" matches both of `.mixedChanges`'s files ("docs/…" and "README.md"), so the kept
        // query still leaves the handback below somewhere to move to.
        press("d", code: 2, on: window)
        try #require(await settles { store.fileTree.searchQuery == "d" })

        press("\r", code: 36, on: window)
        try #require(await settles { store.fileTree.isSearching == false })
        #expect(store.fileTree.searchQuery == "d", "↩ must keep the query")
        #expect(store.state.focus == .fileList, "↩ must spend the press on the field, not on the review")
        try #require(
            await settles { window.firstResponder is NSTextView == false },
            "the field never resigned the keyboard"
        )

        // The handback: a review left deaf behind a closed field is the same bug an earlier release shipped
        // one surface along — proven by a key actually moving the cursor, not by first responder
        // alone. `k`, not `j`: `warmUp` already stepped forward, possibly onto the last file, and
        // no-wrap would then read a live key as a deaf review (ADR-003).
        for _ in 0..<50 where store.state.selectedFileID == selected {
            press("k", code: 40, on: window)
            turnRunLoop()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(
            store.state.selectedFileID != selected,
            "the review answered no key after ↩ — first responder is \(describe(window.firstResponder))"
        )
    }

    @Test("Esc clears the query and gives the keyboard back without leaving the review", .tags(.fileSearch))
    func escapeClearsAndGivesTheKeyboardBack() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges, focus: .fileList)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await warmUp(window, store: store)
        let selected = store.state.selectedFileID

        press("/", code: 44, on: window)
        try #require(await settles { window.firstResponder is NSTextView })
        press("x", code: 7, on: window)
        try #require(await settles { store.fileTree.searchQuery == "x" })

        press("\u{1B}", code: 53, on: window)
        try #require(await settles { store.fileTree.isSearching == false })
        #expect(store.fileTree.searchQuery.isEmpty, "Esc must clear the query")
        #expect(store.state.focus == .fileList, "Esc must spend the press on the field, not leave the review")
        try #require(
            await settles { window.firstResponder is NSTextView == false },
            "the field never resigned the keyboard"
        )

        // `k`, not `j`, for the same no-wrap reason `returnGivesTheKeyboardBackAndKeepsTheQuery` uses it.
        for _ in 0..<50 where store.state.selectedFileID == selected {
            press("k", code: 40, on: window)
            turnRunLoop()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(
            store.state.selectedFileID != selected,
            "the review answered no key after Esc closed the field — first responder is \(describe(window.firstResponder))"
        )
    }

    @Test("A click that makes the field first responder reports isSearching, and typed keys land in it", .tags(.fileSearch))
    func clickingTheFieldReportsSearchingAndTakesTyping() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges, focus: .fileList)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        var field: NSSearchField?
        try #require(await settles { field = searchField(in: window); return field != nil }, "the search field never appeared")
        _ = window.makeFirstResponder(field)

        try #require(await settles { store.fileTree.isSearching }, "a click did not report isSearching")
        try #require(await settles { window.firstResponder is NSTextView })

        press("j", code: 38, on: window)
        try #require(await settles { store.fileTree.searchQuery == "j" }, "typed keys never reached the field")
    }

    @Test("A left-over query does not block the shortcuts overlay or the verdict card", .tags(.fileSearch))
    func aLeftoverQueryDoesNotBlockTheOverlayOrTheVerdictCard() async throws {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let messages = LockIsolated<[String]>([])
        let store = withDependencies {
            $0.reviewAdapter = .submitting(verdicts, messages: messages)
        } operation: {
            Store(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await warmUp(window, store: store)

        // Leave a query behind: `/`, type, `↩` — `isSearching` false, `searchQuery` non-empty.
        press("/", code: 44, on: window)
        try #require(await settles { window.firstResponder is NSTextView })
        press("a", code: 0, on: window)
        try #require(await settles { store.fileTree.searchQuery == "a" })
        press("\r", code: 36, on: window)
        try #require(await settles { store.fileTree.isSearching == false })

        // `?` still opens the shortcuts overlay, and Esc still closes it.
        press("?", code: 44, on: window)
        try #require(await settles { store.isHelpVisible }, "? never opened the reference")
        press("\u{1B}", code: 53, on: window)
        try #require(await settles { store.isHelpVisible == false }, "Esc never closed the reference")

        // The verdict card still opens, still takes typed text, and ⌘⏎ still sends it.
        press("\r", code: 36, modifiers: .command, on: window)
        try #require(await settles { store.submit != nil }, "⌘⏎ never opened the verdict card")
        try await Task.sleep(for: .milliseconds(300))
        let box = try #require(textView(in: window), "the verdict card's box never appeared")
        _ = window.makeFirstResponder(box)
        try await Task.sleep(for: .milliseconds(300))

        press("x", code: 7, on: window)
        try await Task.sleep(for: .milliseconds(300))
        press("\r", code: 36, modifiers: .command, on: window)
        try await Task.sleep(for: .milliseconds(500))

        #expect(verdicts.value == [.comment])
        #expect(messages.value == ["x"])
    }

    @Test("A left-over query does not block the editor", .tags(.fileSearch))
    func aLeftoverQueryDoesNotBlockTheEditor() async throws {
        let edits = LockIsolated<[FileEdit]>([])
        let store = withDependencies {
            $0.reviewAdapter = .editing(edits: edits, reading: DemoRepository.mixedChanges.changedFiles(at: .default))
        } operation: {
            Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try await warmUp(window, store: store)

        press("/", code: 44, on: window)
        try #require(await settles { window.firstResponder is NSTextView })
        press("a", code: 0, on: window)
        try #require(await settles { store.fileTree.searchQuery == "a" })
        press("\r", code: 36, on: window)
        try #require(await settles { store.fileTree.isSearching == false })

        press("i", code: 34, on: window)
        try #require(await settles { store.focus == .insert }, "i never opened the editor")
        try #require(await settles { window.firstResponder is NSTextView })
        guard let editor = window.firstResponder as? NSTextView else {
            Issue.record("the editor never claimed the keyboard")
            return
        }
        editor.insertText("edited", replacementRange: NSRange(location: 0, length: 0))
        try #require(await settles { store.diff.editor.session?.buffer.hasPrefix("edited") == true })

        press("\u{1B}", code: 53, on: window)
        #expect(await settles { store.diff.editor.session == nil }, "Esc never closed the editor")
        try await Task.sleep(for: .milliseconds(200))
        #expect(edits.value.isEmpty, "Esc must discard, not write")
        #expect(store.focus == .diff)
    }

    // MARK: - Reaching into the window

    /// SwiftUI installs the focusable surface a beat after the window appears, and how many beats
    /// is not ours to know — so every case proves the window is actually delivering events before
    /// running its own sequence, the way `ReviewKeyboardUITests.claimFocus` does. `j` is harmless
    /// either way: it moves the selected file from the file list, or the highlighted hunk from the
    /// diff, and this suite cares about neither starting value.
    private func warmUp(_ window: NSWindow, store: StoreOf<ReviewFeature>) async throws {
        let hunk = store.state.diff.highlightedHunkID
        let selected = store.state.selectedFileID
        for _ in 0..<50 where store.state.diff.highlightedHunkID == hunk && store.state.selectedFileID == selected {
            if !window.isKeyWindow {
                window.makeKeyAndOrderFront(nil)
            }
            press("j", code: 38, on: window)
            turnRunLoop()
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(
            store.state.diff.highlightedHunkID != hunk || store.state.selectedFileID != selected,
            "the window never delivered a key event"
        )
    }

    /// Straight to the first responder, which is where a typed character lands — the field, once
    /// it holds the keyboard.
    private func press(
        _ characters: String,
        code: UInt16,
        modifiers: NSEvent.ModifierFlags = [],
        on window: NSWindow
    ) {
        guard let event = keyEvent(characters, code: code, modifiers: modifiers, on: window) else { return }
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
        window.sendEvent(event)
    }

    private func keyEvent(
        _ characters: String,
        code: UInt16,
        modifiers: NSEvent.ModifierFlags,
        on window: NSWindow
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: code
        )
    }

    /// The system control `.searchable` mounts, found the way a reference image is: by walking the
    /// hierarchy the window really has, rather than by asking SwiftUI.
    private func searchField(in window: NSWindow) -> NSSearchField? {
        func collect(_ view: NSView) -> [NSSearchField] {
            (view as? NSSearchField).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect)?.first
    }

    /// The verdict card's box or a composer's — whichever text surface is open.
    private func textView(in window: NSWindow) -> NSTextView? {
        func collect(_ view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect)?.first
    }

    /// Read only when an expectation fails: a responder prints as an address alone, which says
    /// nothing about which view walked off with the keyboard.
    private func describe(_ responder: NSResponder?) -> String {
        guard let responder else { return "nil" }
        return "\(type(of: responder))(\(ObjectIdentifier(responder)))"
    }

    /// Turns the run loop as well as sleeping: focus moves in AppKit's display pass, which a
    /// cooperative sleep alone never reaches (the shape `HunkEditorFocusProofUITests` uses).
    private func settles(within turns: Int = 120, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<turns where !condition() {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(15))
        }
        return condition()
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context, and a
    /// structural view change lands in AppKit's display pass, which a cooperative sleep never
    /// reaches.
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

    /// The review with its motion pinned off, the way the snapshot strategy pins its scale: this
    /// suite measures where the keyboard came to rest, and a glide would have it read that in flight.
    @MainActor
    private func keyWindow(reviewing store: StoreOf<ReviewFeature>) -> NSWindow {
        keyWindow(hosting: ReviewView(store: store).environment(\.animatesMotion, false))
    }
}
