import AppKit
import SwiftUI

/// Reports the window behind a view at attach time. SwiftUI's own state cannot do this job:
/// `@FocusState` tracks SwiftUI's focus, not the AppKit window and first responder.
struct WindowReader: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = ReportingView()
        view.onWindow = { window = $0 }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// Attach time, rather than a one-shot `async` that has nothing to report if the view is
    /// not in a window yet.
    private final class ReportingView: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}
