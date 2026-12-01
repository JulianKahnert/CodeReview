import AppKit
import ComposableArchitecture
import SwiftUI
import TipKit

/// The screen the app opens on: the chooser.
struct LaunchView: View {
    @Bindable var store: StoreOf<LaunchFeature>
    /// SwiftUI's own way to the `Settings` scene, which is what the tip's one action opens.
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        // The app opens here rather than on the last review. `Bundle.main`
        // is read at this one place, where it is the app's own bundle: the component takes
        // both as parameters so a reference image cannot pick up the test runner's.
        RecentReviewsView(
            recents: store.recentContents,
            yourTurn: store.yourTurn,
            waiting: store.waiting,
            isAskingForYourTurn: store.isAskingForYourTurn,
            isAskingForWaiting: store.isAskingForWaiting,
            showsTokenTip: store.tokenTipIsUp,
            showsExampleRepositoryTip: store.exampleRepositoryTipIsUp,
            showsYourTurnGroup: store.showsYourTurnGroup,
            showsWaitingGroup: store.showsWaitingGroup,
            showsLegend: store.showsLegend,
            yourTurnPlaceholder: store.yourTurnPlaceholder,
            waitingPlaceholder: store.waitingPlaceholder,
            recentPlaceholder: store.recentPlaceholder,
            tourStep: store.openRepositoryTourStep,
            launchFailure: store.launchFailure,
            appIcon: NSApp.applicationIconImage,
            version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
            owners: store.owners,
            selectedOwner: Binding(get: { store.selectedOwner }, set: { store.send(.ownerSelected($0)) }),
            onSetUpToken: {
                store.send(.setUpTokenTapped)
                // Opens the pane as a whole, which is enough while it is one Form with no tab bar. Give
                // Settings tabs or sections and this has to become a deep link to the GitHub Token row.
                openSettings()
            },
            onOpenRepository: { store.send(.openRepositoryTapped) },
            onOpenPullRequest: { store.send(.openPullRequestTapped) },
            onOpen: { store.send(.chooserRowOpened($0)) },
            opensOnGitHub: { store.state.opensOnGitHub($0) },
            onOpenOnGitHub: { store.send(.gitHubPageRequested($0)) },
            onCreateExampleRepository: { store.send(.createExampleRepositoryTapped) },
            selection: Binding(get: { store.highlightedChooserRow }, set: { store.send(.chooserSelectionChanged($0)) }),
            handles: { store.state.handles($0) },
            onKey: { store.send(.chooserKeyPressed($0)) }
        )
        // What is waiting is asked for when the chooser appears, and not at launch: every
        // window opens on it and only the first window is told about the launch. The review
        // pane starts its own load from the reducer instead, because opening a repository
        // replaces state behind a view that keeps its identity.
        .task { store.send(.chooserEntered) }
        // Each window runs its own loop into its own store; `.task` is cancelled with the view,
        // which is correct here.
        .task {
            for await status in GitHubTokenTip().statusUpdates {
                store.send(.chooserTipStatusChanged(.token, isAvailable: isAvailable(status)))
            }
        }
        .task {
            for await status in ExampleRepositoryTip().statusUpdates {
                store.send(.chooserTipStatusChanged(.exampleRepository, isAvailable: isAvailable(status)))
            }
        }
    }

    private func isAvailable(_ status: Tips.Status) -> Bool {
        if case .invalidated = status { return false }
        return true
    }
}

#if DEBUG
#Preview("Chooser") {
    LaunchView(store: Store(initialState: LaunchFeature.State()) { LaunchFeature() })
        .frame(width: 600, height: 400)
}
#endif
