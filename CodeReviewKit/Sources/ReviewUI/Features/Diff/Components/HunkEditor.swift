import Models
import SourceLexing
import SwiftUI

/// The insert-mode editing surface, over resolved content rather than the session.
///
/// Pure SwiftUI: the three reasons this was AppKit are each answered by the macOS 26
/// `AttributedString` editor and measured rather than assumed — `Esc` reaches the reducer through
/// `onExitCommand`, `⌘⏎` rides the key-equivalent path, and ⌘Z is the editor's own undo (ADR-010).
struct HunkEditor: View {
    /// The text the reducer owns, which this surface seeds itself from.
    let source: String
    /// UTF-16 offset the caret starts at (ADR-010).
    let caretOffset: Int
    let sourceTokens: [TokenRun]
    let onBufferChange: (String) -> Void
    /// The two keys this surface routes out, because they are presses and what they *mean* is the
    /// reducer's (ADR-008).
    let onEscape: () -> Void
    let onSave: () -> Void
    @Environment(\.theme) private var theme
    /// The buffer as the editor holds it. The reducer owns the text; this holds the same text with
    /// the run colours written onto it, and the two are kept in step below.
    ///
    /// Seeded at construction rather than by a write in `onAppear`: a programmatic write is an
    /// undoable edit, so a buffer written in has an empty string underneath it that `⌘Z` can reach
    /// — and an empty buffer is what `⌘⏎` would then commit.
    @State private var buffer: AttributedString
    @State private var selection: AttributedTextSelection
    @FocusState private var hasKeyboard: Bool
    /// A card of the app is typed into, so the session stands aside while one is up rather than
    /// pulling the keyboard back out of it.
    @Environment(\.isUnderACard) private var isUnderACard

    init(
        source: String,
        caretOffset: Int,
        sourceTokens: [TokenRun],
        onBufferChange: @escaping (String) -> Void,
        onEscape: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) {
        self.source = source
        self.caretOffset = caretOffset
        self.sourceTokens = sourceTokens
        self.onBufferChange = onBufferChange
        self.onEscape = onEscape
        self.onSave = onSave
        let opening = AttributedString(source)
        _buffer = State(initialValue: opening)
        _selection = State(
            initialValue: AttributedTextSelection(
                insertionPoint: Self.index(atUTF16: caretOffset, in: opening)
            )
        )
    }

    var body: some View {
        TextEditor(text: $buffer, selection: $selection)
            .font(theme.fonts.code)
            .plainTextEditing()
            .scrollContentBackground(.hidden)
            // A row inside the diff's own scroll view, so it is exactly as tall as its buffer
            // rather than scrolling within itself (ADR-010).
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(theme.colors.paneBackground)
            .focused($hasKeyboard)
            .onAppear { seed() }
            // The claim retries against the live truth: SwiftUI's focus reconciliation has no
            // documented ordering against the row appearing, and a session whose editor is not
            // first responder looks exactly like a working one (ADR-010).
            .onChange(of: hasKeyboard) { _, has in
                guard !has, !isUnderACard else { return }
                hasKeyboard = true
            }
            // The handover and the handback for a card of the app, the same pair the review itself
            // holds: a claim that answered a card would leave it untypeable and say nothing.
            .onChange(of: isUnderACard) { _, isCovered in
                hasKeyboard = !isCovered
            }
            .onChange(of: buffer) { _, typed in report(typed) }
            // The reducer's own writes — a refused commit handing the words back, a re-read that
            // moved the anchor — and the runs it lexed from them.
            .onChange(of: source) { _, now in adopt(now) }
            // The palette is written into the buffer, so nothing re-reads it: an appearance
            // switched mid-session leaves the session in the old one until it is written again.
            .onChange(of: theme) { _, _ in recolour() }
            .onExitCommand(perform: onEscape)
            .background {
                // ⌘⏎ rides the key-equivalent path, which a text surface never eats — the hidden
                // button below is what catches it.
                Button("", action: onSave)
                    .keyboardShortcut(.return, modifiers: .command)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .focusable(false)
            }
    }

    /// The colours over the characters `init` already seeded, and the keyboard. Runs once, before
    /// anything is typed, so the one undo step it costs sits underneath the typing rather than
    /// between two presses of it.
    private func seed() {
        // The caret after the colours, never before: the selection is still the one `init` built,
        // and a whole-value write is what makes the editor read it again (ADR-010).
        buffer = coloured(buffer)
        selection = AttributedTextSelection(
            insertionPoint: Self.index(atUTF16: caretOffset, in: buffer)
        )
        hasKeyboard = true
    }

    /// Only a *text* change is the reducer's business: the colour pass below rewrites attributes
    /// over the same characters, and reporting that would run keystroke → reducer → recolour
    /// without end.
    private func report(_ typed: AttributedString) {
        let text = String(typed.characters)
        guard text != source else { return }
        onBufferChange(text)
    }

    private func adopt(_ text: String) {
        guard String(buffer.characters) != text else { return }
        buffer = coloured(AttributedString(text))
    }

    /// The same characters in the palette that is current now. One undo step for an appearance
    /// switch, which is a price the session pays once — never per keystroke.
    private func recolour() {
        buffer = coloured(buffer)
    }

    /// An **attribute** pass over the characters that are already there: rebuilding the string
    /// would drop the caret and the undo stack every keystroke (ADR-010).
    private func coloured(_ text: AttributedString) -> AttributedString {
        coloured(text, using: theme)
    }

    private func coloured(_ text: AttributedString, using theme: Theme) -> AttributedString {
        var result = text
        result.foregroundColor = theme.colors.codeForeground
        for run in sourceTokens {
            // Clamped rather than trusted: the buffer the runs were lexed from is a state away,
            // and a range past the end of it would trap.
            guard let range = range(ofUTF16: run.range, in: result) else { continue }
            result[range].foregroundColor = theme.colors.token(for: run.kind)
        }
        return result
    }

    private static func index(atUTF16 offset: Int, in text: AttributedString) -> AttributedString.Index {
        let clamped = min(max(offset, 0), text.utf16.count)
        return text.utf16.index(text.startIndex, offsetBy: clamped)
    }

    private func range(ofUTF16 range: Range<Int>, in text: AttributedString) -> Range<AttributedString.Index>? {
        let length = text.utf16.count
        let start = min(range.lowerBound, length)
        let end = min(range.upperBound, length)
        guard start < end else { return nil }
        return Self.index(atUTF16: start, in: text)..<Self.index(atUTF16: end, in: text)
    }
}

#if DEBUG
import ReviewAdapterDemo

extension HunkEditor {
    /// The colour pass on its own, so `HunkEditorColouringTests` drives what the editor really
    /// runs rather than a copy of it.
    func colouredForTesting(_ text: AttributedString, using theme: Theme) -> AttributedString {
        coloured(text, using: theme)
    }
}

// swiftlint:disable:next todo
// TODO: the richer states this replaced drew the terminal host's inline editor row (#126) —
// rebuild them on `EditorCard` when that host lands.

/// The editing surface on its own, which is what `AttributedEditorSeedProofUITests` types into: the
/// proof is about this app's wiring of `HunkEditor`, not about a `TextEditor` of its own.
struct HunkEditorStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HunkEditor(
            source: "let first = \"🚀\"\n",
            caretOffset: 0,
            sourceTokens: [],
            onBufferChange: { _ in },
            onEscape: {},
            onSave: {}
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(theme.colors.paneBackground)
    }
}
#endif
