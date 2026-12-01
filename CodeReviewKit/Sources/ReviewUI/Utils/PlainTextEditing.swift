import AppKit
import SwiftUI

extension View {
    /// Stops macOS rewriting what is typed into a `TextEditor` — a smart quote in a suggestion is a
    /// suggestion that does not compile, and the machine's own settings decide it otherwise (ADR-010).
    func plainTextEditing() -> some View {
        background(PlainTextEditing())
    }
}

/// Reaches the `NSTextView` a `TextEditor` is made of, because SwiftUI offers no modifier for the
/// substitutions: measured, `autocorrectionDisabled()` answers the spelling checker alone (ADR-010).
private struct PlainTextEditing: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Sibling() }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? Sibling)?.pinTheSubstitutions()
    }

    /// Laid out behind the editor, so the text view is in the nearest ancestor holding one at all.
    final class Sibling: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            pinTheSubstitutions()
        }

        // Re-applied per layout: a text view SwiftUI has rebuilt reads the machine's settings again.
        override func layout() {
            super.layout()
            pinTheSubstitutions()
        }

        func pinTheSubstitutions() {
            for textView in Self.textViews(nearest: superview) {
                textView.isAutomaticQuoteSubstitutionEnabled = false
                textView.isAutomaticDashSubstitutionEnabled = false
                textView.isAutomaticTextReplacementEnabled = false
                textView.isAutomaticSpellingCorrectionEnabled = false
                textView.smartInsertDeleteEnabled = false
            }
        }

        private static func textViews(nearest view: NSView?) -> [NSTextView] {
            guard let view else { return [] }
            let found = descendants(of: view)
            return found.isEmpty ? textViews(nearest: view.superview) : found
        }

        private static func descendants(of view: NSView) -> [NSTextView] {
            (view as? NSTextView).map { [$0] } ?? view.subviews.flatMap(descendants(of:))
        }
    }
}
