import AppKit
import ComposableArchitecture
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// The caret bug, pinned rather than argued about: *every* insert session in a file puts
/// the caret where the session says and holds first responder — the second one in the same file
/// is the case that used to fail (ADR-010). Only a real window can show it — a claim needs
/// something to claim from, and no `TestStore` has a window — so this suite hosts the real
/// `ReviewView` and reads the text view back out of the hierarchy.
///
/// Serialized for the same reason `AppWindowUITests` is: each case builds and tears down a real
/// `NSWindow`.
@Suite("Hunk editor focus", .serialized)
@MainActor
struct HunkEditorFocusProofUITests {
    /// What a settled insert session looks like from outside the editor. The text view is
    /// held rather than its `ObjectIdentifier`: a torn-down view's address is handed straight
    /// back to the next allocation, so only a live reference can tell reuse from recreation.
    private struct Claim {
        let textView: NSTextView
        let isFirstResponder: Bool
        let firstResponder: String
        let caret: Int
        let expectedCaret: Int
    }

    @Test("Every insert session in a file claims the keyboard and places the caret")
    func everySessionClaimsTheCaret() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }
        try #require(store.diff.highlightedHunkID != nil)

        let first = try await enterInsert(in: window, store: store)
        // What a reviewer does with the caret they were given. Without it the second session
        // would inherit an offset that happens to be the right one, and the caret assertion
        // below would pass while the caret is in fact never placed at all.
        first.textView.setSelectedRange(NSRange(location: 0, length: 0))
        try await leaveInsert(in: window, store: store)
        let second = try await enterInsert(in: window, store: store)

        #expect(first.isFirstResponder)
        #expect(first.caret == first.expectedCaret)

        // The row id carries the session's serial, so the second session is a new view rather
        // than the first one's leftovers — the shape the claim and the caret rest on.
        #expect(first.textView !== second.textView, "a second session must not re-use the editor")
        #expect(second.isFirstResponder, "first responder was \(second.firstResponder)")
        #expect(second.caret == second.expectedCaret)
    }

    @Test("Switching files gives the next session a fresh editor, and the caret comes back")
    func aFileChangeResetsTheEditor() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let first = try await enterInsert(in: window, store: store)
        first.textView.setSelectedRange(NSRange(location: 0, length: 0))
        try await leaveInsert(in: window, store: store)

        // Out to the file list, one file on, back into the diff — the reviewer's own route.
        // `DiffView` hangs the scroll view's identity off the file, so this is the one move
        // that replaces the editor instead of re-using it.
        store.press(.escape)
        store.press(.j)
        store.press(.l)
        try #require(await settles { store.selectedFileID == "README.md" && store.focus == .diff })

        let second = try await enterInsert(in: window, store: store)

        #expect(first.textView !== second.textView, "a new file must not re-use the previous editor")
        #expect(second.isFirstResponder, "first responder was \(second.firstResponder)")
        #expect(second.caret == second.expectedCaret)
    }

    /// The colour pass writes the whole buffer back, and a write to the editor's binding is an
    /// edit like any other unless it is told not to be: left registering, every recolour became an
    /// undo step, `⌘Z` stepped over colours instead of over typing, and enough of them handed the
    /// reducer an empty buffer — which `⌘⏎` would then commit as the hunk.
    @Test("Undo steps back over the typing, never over the colour pass")
    func undoStepsOverTypingAndNeverEmptiesTheBuffer() async throws {
        // The Swift fixture, because the pass under test only runs when the runs actually change.
        let store = withDependencies {
            $0.reviewAdapter = .demo(.swiftSource)
        } operation: {
            Store(initialState: .loaded(.swiftSource, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let session = try await enterInsert(in: window, store: store)
        let opening = try #require(store.diff.editor.session?.buffer)
        let textView = session.textView
        textView.setSelectedRange(NSRange(location: 0, length: 0))

        // Through AppKit, so the text view registers exactly what a reviewer's keystroke does.
        textView.insertText("zz", replacementRange: textView.selectedRange())
        try #require(
            await settles { store.diff.editor.session?.buffer == "zz" + opening },
            "the typing never reached the reducer"
        )
        // Long enough for the lex that answers the keystroke, which is what triggers the write.
        _ = await settles(within: 40) { false }

        let undo = try #require(textView.undoManager)
        undo.undo()
        _ = await settles { store.diff.editor.session?.buffer == opening }
        #expect(store.diff.editor.session?.buffer == opening, "the first undo has to reach the typing")

        // And no amount of undoing may take the hunk itself away.
        for _ in 0..<8 where undo.canUndo {
            undo.undo()
            _ = await settles(within: 10) { false }
        }
        #expect(store.diff.editor.session?.buffer.isEmpty == false, "undo emptied the hunk buffer")
    }

    /// What the reducer's own text does to the caret — a refused commit handing the words back, a
    /// re-read that moved the anchor. Measured rather than assumed: the write carries the caret
    /// with it and clamps it to the new length, so the editor needs no restore of its own. The
    /// hazard `seed()` answers is the *fresh* selection `init` builds, which is a different one
    /// (ADR-010).
    @Test("Text handed back by the reducer leaves the caret where the reviewer put it")
    func adoptingTheReducersTextKeepsTheCaret() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.swiftSource)
        } operation: {
            Store(initialState: .loaded(.swiftSource, focus: .diff)) { ReviewFeature() }
        }
        let window = keyWindow(reviewing: store)
        defer { window.dismiss() }

        let session = try await enterInsert(in: window, store: store)
        let textView = session.textView
        let opening = try #require(store.diff.editor.session?.buffer)
        textView.setSelectedRange(NSRange(location: 7, length: 0))
        _ = await settles(within: 20) { false }

        // The reducer's half of the round trip, driven from outside: the editor is handed text it
        // did not type, and longer than what it holds.
        store.send(.diff(.editor(.bufferChanged("// " + opening))))
        _ = await settles { textView.string == "// " + opening }
        #expect(textView.selectedRange().location == 7)

        // And text the caret's offset does not exist in any more.
        store.send(.diff(.editor(.bufferChanged("x"))))
        _ = await settles { textView.string == "x" }
        #expect(textView.selectedRange().location == 1, "the caret has to clamp, never to fall to the start")
    }

    /// The palette is written into the buffer as attributes, so nothing re-reads it: without a
    /// pass of its own the session stays in the appearance it opened in.
    @Test("Switching appearance re-colours the buffer under an open session")
    func anAppearanceSwitchRecoloursTheSession() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.swiftSource)
        } operation: {
            Store(initialState: .loaded(.swiftSource, focus: .diff)) { ReviewFeature() }
        }
        let hosting = NSHostingView(rootView: Themed(store: store, colorScheme: .light))
        let window = keyWindow(hosting: EmptyView())
        window.contentView = hosting
        defer { window.dismiss() }

        let session = try await enterInsert(in: window, store: store)
        let opening = palette(in: session.textView)
        try #require(opening.count > 1, "the fixture has to be coloured for the switch to show")
        session.textView.setSelectedRange(NSRange(location: 7, length: 0))
        _ = await settles(within: 20) { false }

        hosting.rootView = Themed(store: store, colorScheme: .dark)
        _ = await settles { palette(in: session.textView) != opening }

        #expect(palette(in: session.textView) != opening)
        // Attributes over the same characters, and the caret left where it stood.
        #expect(store.diff.editor.session?.buffer.isEmpty == false, "the pass must not touch the text")
        #expect(session.textView.selectedRange().location == 7)
    }

    /// The card the review has no view for here: `⌘O` and `⌘⇧O` stay live mid-session, and a card
    /// raised over one is typed into — so the session has to let go and take the keyboard back
    /// when the card goes.
    @Test("A card raised over a live session is typeable, and the session gets the keyboard back")
    func aCardOverASessionTakesTheKeyboard() async throws {
        let store = withDependencies {
            $0.reviewAdapter = .demo(.mixedChanges)
        } operation: {
            Store(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }
        }
        let hosting = NSHostingView(rootView: Covered(store: store, isUnderACard: false))
        let window = keyWindow(hosting: EmptyView())
        window.contentView = hosting
        defer { window.dismiss() }

        let session = try await enterInsert(in: window, store: store)
        try #require(window.firstResponder === session.textView)

        hosting.rootView = Covered(store: store, isUnderACard: true)
        _ = await settles { window.firstResponder !== session.textView }
        #expect(window.firstResponder !== session.textView, "the session went on claiming under a card")

        hosting.rootView = Covered(store: store, isUnderACard: false)
        _ = await settles { window.firstResponder === session.textView }
        #expect(window.firstResponder === session.textView, "the card going has to hand the session back")
    }

    /// The review under a card this suite can raise from the outside, since nothing here presents
    /// the app's own.
    private struct Covered: View {
        let store: StoreOf<ReviewFeature>
        var isUnderACard: Bool

        var body: some View {
            ReviewView(store: store).environment(\.isUnderACard, isUnderACard)
        }
    }

    /// The review under an appearance this suite switches from the outside. It drives
    /// `colorScheme`, which `ResolvedPaneTheme` re-derives the panes' theme from.
    private struct Themed: View {
        let store: StoreOf<ReviewFeature>
        var colorScheme: ColorScheme

        var body: some View {
            ReviewView(store: store)
                .environment(\.theme, .resolved(for: colorScheme))
                .environment(\.colorScheme, colorScheme)
        }
    }

    /// The distinct colours the buffer is wearing, as hex — a whole appearance in a handful of
    /// short strings, so a failure prints something a reader can compare.
    private func palette(in textView: NSTextView) -> Set<String> {
        guard let storage = textView.textStorage else { return [] }
        var found: Set<String> = []
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            guard let colour = (value as? NSColor)?.usingColorSpace(.sRGB) else { return }
            let channels = [colour.redComponent, colour.greenComponent, colour.blueComponent]
            found.insert(channels.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined())
        }
        return found
    }

    // MARK: - Driving a session

    /// `i` to the store rather than to the window: `ReviewKeyboardUITests` already proves a real
    /// key event gets that far, and what this suite is about starts after it.
    private func enterInsert(
        in window: NSWindow,
        store: StoreOf<ReviewFeature>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> Claim {
        store.press(.i)
        // Opening a session is a round trip through `reviewAdapter.read` now (ADR-010), so focus
        // moves one turn after the press rather than inside it.
        try #require(await settles { store.focus == .insert }, sourceLocation: sourceLocation)
        let expected = try #require(store.diff.editor.session?.initialCaretOffset, sourceLocation: sourceLocation)
        try #require(await settles { editor(in: window) != nil }, sourceLocation: sourceLocation)
        // Another suite's window may have taken key status while this one was suspended, and
        // SwiftUI's focus engine does not move without it. Re-asserted rather than assumed:
        // `.serialized` orders a suite against itself, never against its neighbours.
        if !window.isKeyWindow {
            window.makeKeyAndOrderFront(nil)
        }
        let textView = try #require(editor(in: window), sourceLocation: sourceLocation)
        // Longer than a bare row's claim used to need: the card's own mount — the backdrop, the
        // geometry report its morph reads, the layer's `onAppear` — costs a couple more layout
        // passes before `HunkEditor`'s own claim — and its retry — settles on this
        // specific text view rather than a passing one.
        _ = await settles(within: 80) { window.firstResponder === textView }
        return Claim(
            textView: textView,
            isFirstResponder: window.firstResponder === textView,
            firstResponder: describe(window.firstResponder),
            caret: textView.selectedRange().location,
            expectedCaret: expected
        )
    }

    /// The path `Esc` takes: the text view routes `cancelOperation:` to exactly this press.
    private func leaveInsert(
        in window: NSWindow,
        store: StoreOf<ReviewFeature>,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        store.press(.escape)
        try #require(store.focus == .diff, sourceLocation: sourceLocation)
        try #require(store.diff.editor.session == nil, sourceLocation: sourceLocation)
        // Lets the hierarchy quiesce rather than requiring the view to be gone: when SwiftUI
        // takes a removed row's representable down is its own business, not this suite's.
        _ = await settles(within: 40) { editor(in: window) == nil }
    }

    /// Read only when an expectation fails: a responder prints as an address alone, which
    /// says nothing about which view walked off with the keyboard.
    private func describe(_ responder: NSResponder?) -> String {
        guard let responder else { return "nil" }
        return "\(type(of: responder))(\(ObjectIdentifier(responder)))"
    }

    // MARK: - Reaching into the window

    private func editor(in window: NSWindow) -> NSTextView? {
        func find(_ view: NSView) -> NSTextView? {
            (view as? NSTextView) ?? view.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find)
    }

    /// Turns the run loop as well as sleeping: the editor appears in AppKit's display pass,
    /// which a cooperative sleep alone never reaches (the shape `ReviewKeyboardUITests` uses).
    private func settles(within turns: Int = 120, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<turns where !condition() {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(15))
        }
        return condition()
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context,
    /// and a structural view change lands in AppKit's display pass, which a cooperative
    /// sleep never reaches.
    private func turnRunLoop() {
        CFRunLoopRunInMode(.defaultMode, 0.005, true)
    }

    /// Offscreen so a run flashes no window, but key: `makeFirstResponder` works either way,
    /// while SwiftUI's own focus engine only moves in a key window.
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

    /// The review with its motion pinned off, the way the snapshot strategy pins its scale: these
    /// suites measure where the pane came to rest, and a glide would have them read it in flight.
    @MainActor
    private func keyWindow(reviewing store: StoreOf<ReviewFeature>) -> NSWindow {
        keyWindow(hosting: ReviewView(store: store).environment(\.animatesMotion, false))
    }
}
