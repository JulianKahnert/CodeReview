import AppKit

extension NSWindow {
    /// Takes the hosting view down before the window goes, so SwiftUI tears its own state down
    /// first. Closing the window outright crashes the test process.
    ///
    /// Shared rather than re-declared per suite because leaving one behind is not a tidiness
    /// question: only one window per process can be key, and every suite that hosts a real view
    /// depends on holding that status while it runs.
    @MainActor
    func dismiss() {
        contentView = nil
        orderOut(nil)
    }
}
