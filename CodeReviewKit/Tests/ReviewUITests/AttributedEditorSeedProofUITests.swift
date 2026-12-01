import AppKit
import SwiftUI
import Testing

@testable import ReviewUI

/// The one capability `HunkEditor` needs and the mock did not measure: seeding the caret at the
/// line the cursor was on (ADR-010), in the macOS 26 `AttributedString` `TextEditor`.
@Suite("Attributed editor seeding", .serialized)
@MainActor
struct AttributedEditorSeedProofUITests {
    /// Three offsets rather than one: a caret the editor ignored would sit at zero for all of
    /// them, and a single case seeded at zero would pass on exactly that failure. The fixture
    /// carries an emoji, so a walk in characters lands somewhere else than the editor's own
    /// walk in UTF-16 — over ASCII the two agree and the case proves nothing.
    @Test("A seeded insertion point is where the caret really stands", arguments: [0, 17, 35])
    func aSeededCaretLands(caret: Int) async throws {
        try #require(Self.buffer.utf16.count != Self.buffer.count, "the fixture has to make the two walks differ")
        let window = keyWindow(hosting: SeededEditor(text: Self.buffer, caret: caret))
        defer { window.dismiss() }

        let textView = try #require(await settledTextView(in: window))
        #expect(textView.string == Self.buffer)
        #expect(textView.selectedRange().location == caret)
    }

    /// The second capability the swap needs and the mock did not measure: a source buffer must
    /// come out of the editor exactly as it was typed. A smart quote in a suggestion is a
    /// suggestion that does not compile (ADR-010).
    ///
    /// Driven with a stock machine's settings put back, because the substitutions default to *on*
    /// and this one's are whatever its owner set — the bug is inheriting either answer.
    @Test("Neither text surface lets the machine rewrite what was typed", arguments: Surface.allCases)
    func neitherSurfaceRewritesWhatWasTyped(surface: Surface) async throws {
        try await withTheStockTextSettings {
            let window = keyWindow(hosting: surface.view)
            defer { window.dismiss() }

            let textView = try #require(await settledTextView(in: window))
            window.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            for character in Self.typed {
                textView.insertText(String(character), replacementRange: textView.selectedRange())
            }
            turnRunLoop()

            #expect(textView.string.hasPrefix(Self.typed))
            #expect(textView.isAutomaticQuoteSubstitutionEnabled == false)
            #expect(textView.isAutomaticDashSubstitutionEnabled == false)
            #expect(textView.isAutomaticTextReplacementEnabled == false)
            #expect(textView.smartInsertDeleteEnabled == false)
        }
    }

    /// The third capability, and the reason the AppKit view carried an `intrinsicContentSize` at
    /// all: the editor is a row inside the diff's own scroll view, so it has to be exactly as tall
    /// as its buffer rather than take every point it is offered (ADR-010).
    @Test("The editor hugs its buffer instead of filling the pane")
    func theEditorHugsItsBuffer() async throws {
        let window = keyWindow(hosting: HuggingEditor(text: Self.buffer))
        defer { window.dismiss() }

        let textView = try #require(await settledTextView(in: window))
        // Three short lines in a 200 pt window: filling would be an order of magnitude taller.
        #expect(textView.frame.height < 90)
        #expect(textView.frame.height > 20)
    }

    /// Both surfaces the reviewer types into, each rendered by the catalogue view the reference
    /// images are taken from — so this pins the app's own wiring, not a `TextEditor` of its own.
    enum Surface: String, CaseIterable, CustomStringConvertible {
        case hunkEditor
        case commentComposer

        var description: String { rawValue }

        @MainActor
        @ViewBuilder
        var view: some View {
            switch self {
            case .hunkEditor: HunkEditorStates()
            case .commentComposer: CommentComposerStates()
            }
        }
    }

    /// A straight quote, a double hyphen and a smart-insert candidate — the three things the
    /// system rewrites, in one string.
    private static let typed = "\"a\" -- b"

    private static let buffer = """
    let first = "🚀"
    let 名前 = "second"
    let third = 3
    """

    /// Runs `body` with the substitutions macOS ships switched **on**, whatever this machine's
    /// own System Settings say — the argument domain outranks them and is never persisted.
    private func withTheStockTextSettings(_ body: () async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(
            arguments.merging(
                [
                    "NSAutomaticQuoteSubstitutionEnabled": true,
                    "NSAutomaticDashSubstitutionEnabled": true,
                    "NSAutomaticTextReplacementEnabled": true,
                    "NSAutomaticSpellingCorrectionEnabled": true
                ],
                uniquingKeysWith: { _, stock in stock }
            ),
            forName: UserDefaults.argumentDomain
        )
        defer {
            defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        }
        try await body()
    }

    private struct SeededEditor: View {
        @State private var text: AttributedString
        @State private var selection: AttributedTextSelection

        /// Seeded in UTF-16 units, which is what `HunkEditor` walks and what `NSTextView` reports.
        init(text: String, caret: Int) {
            let attributed = AttributedString(text)
            let index = attributed.utf16.index(attributed.startIndex, offsetBy: caret)
            _text = State(initialValue: attributed)
            _selection = State(initialValue: AttributedTextSelection(insertionPoint: index))
        }

        var body: some View {
            TextEditor(text: $text, selection: $selection)
        }
    }

    private struct HuggingEditor: View {
        @State private var text: AttributedString
        @State private var selection = AttributedTextSelection()

        init(text: String) {
            _text = State(initialValue: AttributedString(text))
        }

        var body: some View {
            ScrollView {
                VStack(spacing: 0) {
                    TextEditor(text: $text, selection: $selection)
                        .scrollDisabled(true)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func keyWindow(hosting view: some View) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 600, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: view)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    private func settledTextView(in window: NSWindow) async -> NSTextView? {
        for _ in 0..<100 {
            turnRunLoop()
            try? await Task.sleep(for: .milliseconds(15))
            if let found = textViews(in: window).first, found.string.isEmpty == false {
                return found
            }
        }
        return textViews(in: window).first
    }

    /// Deliberately not `async`: turning the run loop is unavailable from an async context, and
    /// the appearance that installs the text view lands in AppKit's display pass.
    private func turnRunLoop() {
        CFRunLoopRunInMode(.defaultMode, 0.005, true)
    }

    private func textViews(in window: NSWindow) -> [NSTextView] {
        func collect(_ view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(collect)
        }
        return window.contentView.map(collect) ?? []
    }
}
