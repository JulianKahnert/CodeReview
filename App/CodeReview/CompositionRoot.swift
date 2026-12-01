import AppKit
import Dependencies
import Models
import ReviewAdapterGitHub
import ReviewAdapterLocal

/// The one place both adapters are seen at once (#118): everywhere else, `Models` and its port are
/// the whole of what a target may know about the seam. `@retroactive` because neither `ReviewAdapter`
/// nor `DependencyKey` is declared here — the conformance belongs to the app, not to `Models`, which
/// would otherwise have to import both adapters to state it.
extension ReviewAdapter: @retroactive DependencyKey {
    public static let liveValue = ReviewAdapter.routed(local: .libGit2, gitHub: .gitHubPullRequest)
}

/// Registered here rather than in either adapter: `show` (`ReviewAdapterGitHub`) and the pull
/// request's own page (`ReviewUI`) both open a URL, and neither target is the browser's owner.
extension WebBrowser: @retroactive DependencyKey {
    public static let liveValue = Self(
        open: { NSWorkspace.shared.open($0, configuration: .init(), completionHandler: nil) }
    )
}
