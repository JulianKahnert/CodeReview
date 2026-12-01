#if DEBUG
import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo
import SwiftUI

/// One App Store screenshot: the app launched with `-screenshotCase <rawValue>` opens straight on
/// this review of a `.demo` fixture, and the raw value is the PNG's file name.
public enum ScreenshotCase: String, CaseIterable, Sendable {
    case diff = "01-diff"
    case pullRequest = "02-pull-request"
    case staging = "03-staging"
    case chooser = "04-chooser"
    case pullRequestInfo = "05-pull-request-info"

    /// The case the launch arguments asked for, `nil` in every ordinary run.
    public static var requested: Self? {
        UserDefaults.standard.string(forKey: "screenshotCase").flatMap(Self.init(rawValue:))
    }

    /// The catalogue case it renders, so a screenshot is a screen the previews already show.
    var previewCase: PreviewCase {
        switch self {
        case .diff: PreviewCase(.storeWorkingTree, focus: .diff)
        case .pullRequest: PreviewCase(.storePullRequest, focus: .diff, comments: .marked)
        case .staging: PreviewCase(.storeWorkingTree, focus: .lines, marks: .splitSeam)
        case .chooser: PreviewCase(.storeWorkingTree, focus: .diff)
        case .pullRequestInfo: PreviewCase(.storePullRequest, focus: .diff)
        }
    }

    /// Swaps every dependency for its preview value and the review for the fixture. Has to run
    /// before the first store is built, which reads the dependencies as soon as it exists.
    public static func prepareIfRequested() {
        guard let requested else { return }
        let testCase = requested.previewCase
        prepareDependencies {
            $0.context = .preview
            $0.reviewAdapter = .demo(testCase.repository, marks: testCase.marks)
            $0.reviewRequests = .chooserFixture
            $0.gitHubTokenStore.read = { "screenshot" }
        }
    }

    public var initialState: AppFeature.State {
        guard self == .chooser else { return AppFeature.State(review: previewCase.initialState) }
        let state = AppFeature.State()
        state.launch.$recentReviews.withLock { $0 = RecentReview.chooserFixture }
        return state
    }

    /// Loads the review and presses what the case needs once it has landed; the pull request
    /// also opens its comment layer, which no catalogue case does.
    @MainActor
    public func activate(_ store: StoreOf<AppFeature>) async {
        guard self != .chooser else { return }
        await store.send(.review(.onTask)).finish()
        guard let review = store.scope(state: \.review, action: \.review) else { return }
        await previewCase.settle(review)
        switch self {
        case .pullRequest: review.send(.keyPressed(KeyInput(.c)))
        case .pullRequestInfo: review.send(.infoToggled)
        default: break
        }
    }
}

#Preview("01-diff") { ScreenshotPreview(screenshot: .diff) }
#Preview("02-pull-request") { ScreenshotPreview(screenshot: .pullRequest) }
#Preview("03-staging") { ScreenshotPreview(screenshot: .staging) }
#Preview("04-chooser") { ScreenshotPreview(screenshot: .chooser) }
#Preview("05-pull-request-info") { ScreenshotPreview(screenshot: .pullRequestInfo) }

/// The chooser as somebody working on `pantry` sees it: their own pull requests, two review requests, and the
/// working tree and pull request they opened before.
private extension ReviewRequests {
    static let chooserFixture = Self(
        reviewRequests: {
            [
                ReviewRequest(url: lowStock, title: "Warn when a staple runs low", updated: Date(timeIntervalSinceNow: -2 * 3_600), requester: "noor"),
                ReviewRequest(url: barcode, title: "Scan barcodes into the shopping list", updated: Date(timeIntervalSinceNow: -26 * 3_600), isDraft: true, requester: "ben")
            ]
        },
        ownPullRequests: {
            [
                OwnPullRequest(
                    url: aisles,
                    title: "Group the shopping list by aisle",
                    updated: Date(timeIntervalSinceNow: -5 * 3_600),
                    isDraft: false,
                    base: "main",
                    review: HumanReview(.changesRequested, by: "noor"),
                    unresolvedThreads: 2
                ),
                OwnPullRequest(
                    url: units,
                    title: "Convert units when a recipe is scaled",
                    updated: Date(timeIntervalSinceNow: -30 * 3_600),
                    isDraft: false,
                    base: "main",
                    review: HumanReview(.approved, by: "ben")
                ),
                OwnPullRequest(
                    url: sharing,
                    title: "Share a list by link",
                    updated: Date(timeIntervalSinceNow: -50 * 3_600),
                    isDraft: false,
                    base: "main",
                    checks: .running
                )
            ]
        },
        states: { urls in
            Dictionary(uniqueKeysWithValues: urls.compactMap { url in fixtureFacts[url].map { (url, $0) } })
        },
        facts: { fixtureFacts[$0] }
    )

    static let lowStock = URL(string: "https://github.com/pantry-app/pantry/pull/131") ?? URL(filePath: "/")
    static let barcode = URL(string: "https://github.com/pantry-app/pantry/pull/127") ?? URL(filePath: "/")
    static let expiry = URL(string: "https://github.com/pantry-app/pantry/pull/128") ?? URL(filePath: "/")
    static let aisles = URL(string: "https://github.com/pantry-app/pantry/pull/134") ?? URL(filePath: "/")
    static let units = URL(string: "https://github.com/pantry-app/pantry/pull/129") ?? URL(filePath: "/")
    static let sharing = URL(string: "https://github.com/pantry-app/pantry-web/pull/58") ?? URL(filePath: "/")

    static let fixtureFacts: [URL: PullRequestFacts] = [
        lowStock: facts("Warn when a staple runs low", .open),
        barcode: facts("Scan barcodes into the shopping list", .draft),
        expiry: facts("Remind two days before food expires", .open)
    ]

    static func facts(_ title: String, _ state: PullRequestFacts.State) -> PullRequestFacts {
        PullRequestFacts(title: title, body: "", author: "", baseBranch: "", headBranch: "", state: state)
    }
}

private extension RecentReview {
    static var chooserFixture: [Self] {
        [
            PullRequestLocator(owner: "pantry-app", repository: "pantry", number: 128)
                .map { .pullRequest($0, at: Date(timeIntervalSinceNow: -40 * 60)) },
            GrantID(rawValue: "pantry").map {
                .workingTree(grant: $0, label: "/Users/demo/Developer/pantry", at: Date(timeIntervalSinceNow: -3 * 3_600))
            },
            GrantID(rawValue: "pantry-web").map {
                .workingTree(grant: $0, label: "/Users/demo/Developer/pantry-web", at: Date(timeIntervalSinceNow: -2 * 86_400))
            }
        ].compactMap(\.self)
    }
}

private struct ScreenshotPreview: View {
    let screenshot: ScreenshotCase
    @State private var store: StoreOf<AppFeature>

    init(screenshot: ScreenshotCase) {
        self.screenshot = screenshot
        let testCase = screenshot.previewCase
        _store = State(initialValue: withDependencies {
            $0.reviewAdapter = .demo(testCase.repository, marks: testCase.marks)
            $0.reviewRequests = .chooserFixture
            $0.gitHubTokenStore.read = { "screenshot" }
        } operation: {
            Store(initialState: screenshot.initialState) { AppFeature() }
        })
    }

    var body: some View {
        AppView(store: store)
            .frame(width: 1440, height: 900)
            .task { await screenshot.activate(store) }
    }
}
#endif
