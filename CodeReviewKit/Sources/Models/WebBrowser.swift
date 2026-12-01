import Dependencies
import DependenciesMacros
import Foundation

/// Opening a URL in the default browser, through `NSWorkspace` rather than swift-dependencies'
/// `\.openURL`, whose live value refuses outside a view hierarchy. Used from both
/// `ReviewUI` (the pull request's own page) and `ReviewAdapterGitHub` (`show`'s diff anchor), so
/// its `liveValue` is registered in the app's composition root rather than in either (ADR-004).
@DependencyClient
public struct WebBrowser: Sendable {
    public var open: @Sendable (_ url: URL) -> Void
}

extension WebBrowser: TestDependencyKey {
    /// Unimplemented rather than a silent no-op: a test that reaches the browser has to say so.
    public static let testValue = Self()

    #if DEBUG
    public static let previewValue = Self(open: { _ in })
    #endif
}

extension DependencyValues {
    public var webBrowser: WebBrowser {
        get { self[WebBrowser.self] }
        set { self[WebBrowser.self] = newValue }
    }
}
