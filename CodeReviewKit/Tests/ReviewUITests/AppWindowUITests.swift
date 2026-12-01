import AppKit
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

// Drives the real view hierarchy rather than the reducer alone, for the one thing no
// TestStore can see: two windows are two stores, so only a real pair of
// them proves the reviews stay independent. What one store does on its own belongs to
// `AppFeatureTests`, which drives the reducer and needs no window.
//
// Serialized because the case puts real `NSWindow`s on screen, and AppKit does not
// take kindly to two of them being built and torn down interleaved. `.dependencies`
// quarantines `@Shared(.recentReviews)` from `AppFeatureTests` and `LaunchFeatureTests`,
// which would otherwise race this suite for the same in-memory storage.
@Suite("App window", .serialized, .dependencies { $0.mcpBridge = .previewValue })
@MainActor
struct AppWindowUITests {

    @Test("Two windows review two repositories without touching each other", .tags(.manyWindows))
    func twoWindowsHoldTwoIndependentReviews() async throws {
        let first = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let second = URL(filePath: "/demo/second", directoryHint: .isDirectory)
        @Shared(.recentReviews) var recentReviews: [RecentReview] = []
        $recentReviews.withLock { $0 = [] }

        // Two stores are what two windows *are*: the app shell holds one per
        // window in `@State`, so a window's lifetime is its review's. Nothing here is shared but
        // the chooser's list, which is deliberate — a repository opened in one window is at the
        // head of the list the next window offers.
        let stores = [first, second].map { repository in
            withDependencies {
                $0.reviewAdapter = .perRepository { url in
                    url == first
                        ? DemoRepository.mixedChanges.changedFiles
                        : DemoRepository.nestedFolders.changedFiles
                }
                $0.workingTreeGrants = .scripted()
                $0.reviewRequests.reviewRequests = { [] }
                $0.reviewRequests.ownPullRequests = { [] }
                $0.gitHubTokenStore = .noToken
                $0.date = .constant(Date(timeIntervalSince1970: 1_770_000_000))
            } operation: {
                (repository, Store(initialState: AppFeature.State()) { AppFeature() })
            }
        }

        let windows = stores.map { hostOffscreen(AppView(store: $0.1)) }
        defer { windows.forEach { $0.dismiss() } }

        for (repository, store) in stores {
            store.send(.launch(.repositoryOpened(repository)))
        }
        for (repository, store) in stores {
            try await settle {
                store.review?.review == .workingTree(WorkingTreeGrants.grantForTesting(repository))
                    && store.review?.files.isEmpty == false
            }
        }

        // Each window still holds the review it was given: neither replaced the other's.
        #expect(stores[0].1.review?.files.map(\.path) == ["README.md", "docs/user-stories.md"])
        #expect(stores[1].1.review?.files.contains { $0.path == "Package.swift" } == true)
        // And each window is named after its own repository, which is what tells the two apart in
        // the Window menu — the only place a reviewer sees them side by side.
        #expect(stores.map(\.1.windowTitle) == ["first", "second"])
        // One list behind both, holding both.
        #expect(Set(recentReviews.map(\.id)) == Set([first, second].map { recorded($0).id }))
    }

    @Test("A window that closes takes its review off the process-wide count", .tags(.clipboardSuggestion))
    func closingAWindowReleasesItsReview() async throws {
        let repository = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        emptyTheChooser()
        @Shared(.reviewsOnScreen) var reviewsOnScreen = ReviewsOnScreen()

        let store = withDependencies {
            $0.reviewAdapter = .perRepository { _ in DemoRepository.mixedChanges.changedFiles }
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore = .noToken
            $0.date = .constant(openedAt)
        } operation: {
            Store(initialState: AppFeature.State()) { AppFeature() }
        }
        let window = hostOffscreen(AppView(store: store))
        store.send(.launch(.repositoryOpened(repository)))
        let review = ReviewRef.workingTree(WorkingTreeGrants.grantForTesting(repository))
        try await settle { store.review?.review == review }
        try #require(reviewsOnScreen.holds(review))

        window.dismiss()

        // Only a real window proves `.onDisappear` fires; without it the offer for this review
        // would stay suppressed for the rest of the session (issue #101).
        try await settle { reviewsOnScreen.holds(review) == false }
    }
}

// MARK: - Hosting

/// Puts `view` in an offscreen window, because SwiftUI only runs `.task` once a view
/// has actually appeared in a window.
@MainActor
private func hostOffscreen(_ view: some View) -> NSWindow {
    let window = NSWindow(
        contentRect: CGRect(origin: .zero, size: CGSize(width: 900, height: 600)),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.contentView = NSHostingView(rootView: view)
    window.orderBack(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    return window
}

/// Waits for `condition`, driving SwiftUI in between. Fails the test rather than hanging if
/// it never becomes true.
///
/// Counts turns rather than seconds, because the load a full run puts on the main actor
/// decides how long a turn takes but not how many are needed (the shape
/// `ReviewKeyboardUITests` uses).
@MainActor
private func settle(
    within turns: Int = 200,
    sourceLocation: SourceLocation = #_sourceLocation,
    until condition: @MainActor () -> Bool
) async throws {
    for _ in 0..<turns where !condition() {
        turnRunLoop()
        try await Task.sleep(for: .milliseconds(5))
    }
    if condition() { return }
    Issue.record("The view never reached the expected state within \(turns) turns.", sourceLocation: sourceLocation)
}

/// Deliberately not `async`: turning the run loop is unavailable from an async context, and
/// the appearance that starts the load lands in AppKit's display pass, which a cooperative
/// sleep never reaches.
@MainActor
private func turnRunLoop() {
    CFRunLoopRunInMode(.defaultMode, 0.005, true)
}
