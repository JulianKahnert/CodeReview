import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import ReviewAdapterDemo
import Testing
import TestSupport

@testable import ReviewUI

/// `LaunchFeature` on its own: the chooser, both open doors, the root-grant flow and the token
/// prompt's composition — asserting the `.delegate` it emits rather than an installed review,
/// which is `AppFeatureTests`' concern.
///
/// `.dependencies` quarantines every dependency, `@Shared(.recentReviews)`'s in-memory storage
/// included, from every other test: without it, `FileStorageKey`'s `testValue` is one store for
/// the whole process, not one per test, and two tests running concurrently could reset or record
/// through each other's rows.
@Suite("Launch feature", .dependencies)
@MainActor
struct LaunchFeatureTests {
    @Test("A row whose grant no longer resolves is dropped, with a reason", .tags(.recentReviews))
    func aRowWhoseGrantNoLongerResolvesIsDropped() async {
        let gone = URL(filePath: "/demo/gone", directoryHint: .isDirectory)
        let row = recorded(gone)
        emptyTheChooser(with: [row])

        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(resolves: false)
        }

        // Reported, not swallowed — the reviewer clicked this row. And dropped, because a row that
        // addresses nothing must not sit in the list offering to open again.
        await store.send(.recentReviewOpened(row.id)) {
            $0.$recentReviews.withLock { $0 = [] }
            $0.launchFailure = "That repository could not be opened. It may have been moved or deleted."
        }
    }

    @Test("Opening a repository puts it at the head of the chooser", .tags(.recentReviews))
    func openingRecordsTheRepository() async {
        let first = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let second = URL(filePath: "/demo/second", directoryHint: .isDirectory)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        // What a row carries is the *grant*, not the path it was given for: a path grants nothing
        // after a relaunch under the sandbox (issue #48). The path is how the row is labelled and
        // how it is recognised again, and nothing else.
        await store.send(.repositoryOpened(first)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(first)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)

        // The newer one goes above the older, which is the whole of "sorted by last opened".
        await store.send(.repositoryOpened(second)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(second), recorded(first)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)

        #expect(store.state.recentContents.map(\.row.label) == ["second", "first"])
    }

    @Test("Reopening a repository moves its row rather than adding a second", .tags(.recentReviews))
    func reopeningMovesTheRowRatherThanDuplicatingIt() async {
        let first = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let second = URL(filePath: "/demo/second", directoryHint: .isDirectory)
        emptyTheChooser(with: [recorded(second), recorded(first)])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }

        await store.send(.repositoryOpened(first)) {
            $0.$recentReviews.withLock { $0 = [recorded(first), recorded(second)] }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)

        #expect(store.state.recentReviews.count == 2)
    }

    @Test("The chooser keeps twenty rows, and the oldest falls off", .tags(.recentReviews))
    func theChooserKeepsTwentyRows() async {
        // A full display page, newest first — the shape `recording` maintains; the store itself
        // reaches fifty times further back, so this is `recentContents`' own limit rather
        // than `recentReviews`' — proven at the model level in `RecentReviewTests`.
        let existing = (0..<[RecentReview].displayLimit).map { index in
            recorded(URL(filePath: "/demo/repo\(index)", directoryHint: .isDirectory))
        }
        emptyTheChooser(with: existing)
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        let oneTooMany = URL(filePath: "/demo/oneTooMany", directoryHint: .isDirectory)
        // Nothing falls off the *store*: it reaches fifty times further back than the display
        // page shows, and twenty-one rows is nowhere near that limit.
        await store.send(.repositoryOpened(oneTooMany)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(oneTooMany)] + existing }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)

        #expect(store.state.recentContents.count == [RecentReview].displayLimit)
        // The oldest row, and only it, is the one that fell off the *display* page.
        #expect(store.state.recentContents.contains { $0.row.label == "repo19" } == false)
    }

    // MARK: - The sweep (issue #56)

    @Test("A working-tree row whose bookmark no longer resolves is gone, with no banner", .tags(.staleRecentRows))
    func aStaleWorkingTreeRowIsSweptSilently() async {
        let gone = URL(filePath: "/demo/gone", directoryHint: .isDirectory)
        emptyTheChooser(with: [recorded(gone)])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(resolves: false)
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        // `hasSweptFullStore` flips inside `fullSweepRequested`'s own handler now, sent right
        // after the window's own answer — but every `receive` below shares the one `@Shared` box,
        // so the flip is observable at the first one that runs, not tied to which action caused
        // it (issue #118 re-check).
        await store.receive(\.staleRowsFound) {
            $0.$recentReviews.withLock { $0 = [] }
            $0.$hasSweptFullStore.withLock { $0 = true }
        }
        await store.receive(\.fullSweepRequested)
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }
        // The full-store sweep's own effect runs concurrently with the network calls above, so its
        // answer can land after them — it runs over the same short list here, and finds the
        // identical row gone a second time, with the same empty diff.
        await store.receive(\.staleRowsFound)

        // Nobody asked for this row, so unlike a refused click, nothing is reported.
        #expect(store.state.launchFailure == nil)
    }

    @Test("A row on a volume that is not mounted is kept", .tags(.staleRecentRows))
    func aRowOnAnUnmountedVolumeSurvives() async {
        // Whether an unplugged drive is left unprobed — which is what keeps the sweep from
        // mounting it back — is `WorkingTreeGrantsTests`' own claim, below the seam this reducer
        // never reaches past. What this level can see is the outcome: the row survives.
        let unplugged = URL(filePath: "/Volumes/NoSuchVolumeForTests/repo", directoryHint: .isDirectory)
        emptyTheChooser(with: [recorded(unplugged)])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        }

        // No `staleRowsFound` — an unplugged drive is not a deleted worktree, and the store is
        // exhaustive, so receiving one here would fail this test.
        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }

        #expect(store.state.recentReviews == [recorded(unplugged)])
    }

    @Test("A worktree row whose supporting bookmark no longer resolves is swept too", .tags(.staleRecentRows))
    func aWorktreeRowWithAStaleSupportingBookmarkIsSwept() async {
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        emptyTheChooser(with: [recorded(worktree, supporting: main)])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(unresolvable: main)
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.staleRowsFound) {
            $0.$recentReviews.withLock { $0 = [] }
            $0.$hasSweptFullStore.withLock { $0 = true }
        }
        await store.receive(\.fullSweepRequested)
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }
        // The full-store sweep's own effect runs concurrently with the network calls above, so its
        // answer can land after them — it runs over the same short list here, and finds the
        // identical row gone a second time, with the same empty diff.
        await store.receive(\.staleRowsFound)

        // Half a worktree's grant is no grant (ADR-011) — and the sweep never took a scope to
        // begin with, only probed one, so there is nothing here for it to give back either.
    }

    @Test("A pull request row and a resolving working-tree row both survive the sweep", .tags(.staleRecentRows))
    func resolvingRowsSurviveTheSweep() async {
        let staying = URL(filePath: "/demo/staying", directoryHint: .isDirectory)
        let pullRequest = RecentReview.pullRequest(DemoRepository.pullRequestURL, at: openedAt)
        emptyTheChooser(with: [pullRequest, recorded(staying)])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }
        await store.receive(\.pullRequestStatesResponse)

        // The happy path runs for every row on every activation: neither the pull request nor the
        // resolving working tree is dropped — and the sweep itself never takes a scope, so nothing
        // here is released either (ADR-011).
        #expect(store.state.recentReviews == [pullRequest, recorded(staying)])
    }

    @Test("The chooser takes the colour and the title of the rows the host answered about, and leaves the rest alone",
          .tags(.pullRequestStateColour, .pullRequestRowTitle))
    func chooserRowsTakeTheStateTheHostAnswered() async throws {
        let merged = DemoRepository.pullRequestURL
        let unanswered = try #require(URL(string: "https://github.com/JulianKahnert/CodeReview/pull/43"))
        let tree = URL(filePath: "/demo/staying", directoryHint: .isDirectory)
        emptyTheChooser(with: [
            .pullRequest(merged, at: openedAt),
            .pullRequest(unanswered, at: openedAt),
            recorded(tree)
        ])
        let facts = PullRequestFacts(
            title: "Widen the context around a change",
            body: "",
            author: "octo",
            baseBranch: "main",
            headBranch: "widen-context",
            state: .merged
        )
        let asked = LockIsolated<[URL]>([])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { urls in
                asked.setValue(urls)
                return [merged: facts]
            }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }
        await store.receive(\.pullRequestStatesResponse) { $0.pullRequestFacts = [merged: facts] }

        // Only the pull requests are asked about — a working tree has no state to read.
        #expect(asked.value == [merged, unanswered])
        // And the row the host would not answer for looks exactly as it did before.
        #expect(store.state.recentContents.map(\.row.bar) == [.state(.merged), .unknown, .local])
        // The title comes from the very same read as the colour — no second fetch for it.
        #expect(store.state.recentContents.first?.row.title == facts.title)
    }

    // MARK: - Review requests

    @Test(
        "The chooser lists the pull requests waiting on the reviewer, above the recent ones",
        .tags(.reviewRequests)
    )
    func theChooserListsWhatIsWaiting() async throws {
        emptyTheChooser()
        let waiting = try waitingReview()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [waiting] }
            $0.answerOnTheDay(of: waiting)
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([waiting.dated()]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }

        #expect(store.state.reviewRequestRows.map(\.row.title) == ["Widen the context around a change"])
        #expect(store.state.reviewRequestRows.map(\.row.label) == ["review#41"])
    }

    @Test(
        "With no token there is nothing waiting, and the chooser is the one that shipped without it",
        .tags(.reviewRequests)
    )
    func noTokenIsNoSection() async {
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }

        #expect(store.state.reviewRequestRows.isEmpty)
    }

    // MARK: - Asking the host about the rows

    @Test(
        "Only the recent rows are asked about, in one batched call — the search already answered for the rest",
        .tags(.chooserStateBars)
    )
    func onlyRecentRowsAreBatched() async throws {
        let waiting = try waitingReview()
        let recentURL = DemoRepository.pullRequestURL
        emptyTheChooser(with: [.pullRequest(recentURL, at: openedAt)])
        let asked = LockIsolated<[URL]>([])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [waiting] }
            $0.answerOnTheDay(of: waiting)
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { urls in
                asked.setValue(urls)
                return [:]
            }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([waiting.dated()]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }
        await store.receive(\.pullRequestStatesResponse)

        #expect(asked.value == [recentURL])
    }

    @Test(
        "A pull request waiting on the reviewer and among the recent rows is asked about once",
        .tags(.chooserStateBars)
    )
    func aSharedPullRequestIsAskedAboutOnce() async throws {
        let waiting = try waitingReview()
        emptyTheChooser(with: [.pullRequest(waiting.url, at: openedAt)])
        let asked = LockIsolated<[URL]>([])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.reviewRequests.reviewRequests = { [waiting] }
            $0.answerOnTheDay(of: waiting)
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { urls in
                asked.setValue(urls)
                return [:]
            }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([waiting.dated()]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }
        await store.receive(\.pullRequestStatesResponse)

        #expect(asked.value == [waiting.url])
    }

    @Test("The tip appears on a machine with no token, and not on one that already has one", .tags(.tokenTip))
    func theTipTracksWhetherATokenExists() async {
        emptyTheChooser()
        let withToken = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { "ghp_already_there" }
        }

        await withToken.send(.chooserAppeared)
        await withToken.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await withToken.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([]) }
        await withToken.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }

        #expect(withToken.state.showsTokenTip == false)
    }

    @Test("Saving a token from the chooser's own tip takes the tip down", .tags(.tokenTip))
    func savingATokenTakesTheTipDown() async {
        let saved = LockIsolated<[String]>([])
        // The tip already showing and the prompt already up: how either got there is
        // `theTipTracksWhetherATokenExists`'s claim, not this one's — only that saving takes
        // both down together.
        var state = LaunchFeature.State()
        state.showsTokenTip = true
        state.tokenPrompt = TokenPromptFeature.State(pullRequest: nil)
        let store = TestStore(initialState: state) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
            $0.gitHubTokenStore.save = { token in saved.withValue { $0.append(token) } }
        }

        await store.send(.tokenPrompt(.tokenChanged("ghp_typed"))) { $0.tokenPrompt?.token = "ghp_typed" }
        await store.send(.tokenPrompt(.saveTapped))
        await store.receive(\.tokenPrompt.delegate.saved) {
            $0.tokenPrompt = nil
            $0.showsTokenTip = false
        }

        #expect(saved.value == ["ghp_typed"])
    }

    @Test("Create Example Repository ends in the same door ⌘O uses", .tags(.exampleRepository))
    func creatingTheExampleRepositoryOpensIt() async {
        let example = URL(filePath: "/demo/example-repository", directoryHint: .isDirectory)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.exampleRepository.create = { example }
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.createExampleRepositoryTapped) {
            $0.isCreatingExampleRepository = true
        }
        // Everything downstream resolves synchronously, so the cascade settles by this one
        // `receive` — the later two carry no further change of their own.
        await store.receive(\.repositoryOpened) { state in
            state.isCreatingExampleRepository = false
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(example)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)
    }

    @Test("A failed create shows a banner and clears the flag, with the tip still up", .tags(.exampleRepository))
    func aFailedCreateShowsABannerAndClearsTheFlag() async {
        struct FixtureFailure: Error {}
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.exampleRepository.create = { throw FixtureFailure() }
        }

        await store.send(.createExampleRepositoryTapped) {
            $0.isCreatingExampleRepository = true
        }
        await store.receive(\.exampleRepositoryFailed) {
            $0.isCreatingExampleRepository = false
            $0.launchFailure = "The example repository could not be created."
        }
        #expect(store.state.exampleRepositoryTipIsUp)
    }

    @Test("A second tap while the first is still building the repository is dropped", .tags(.exampleRepository))
    func aSecondTapWhileCreatingIsDropped() async {
        let example = URL(filePath: "/demo/example-repository", directoryHint: .isDirectory)
        let held = AsyncStream<Void>.makeStream()
        let callCount = LockIsolated(0)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.exampleRepository.create = {
                callCount.withValue { $0 += 1 }
                for await _ in held.stream { break }
                return example
            }
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.createExampleRepositoryTapped) {
            $0.isCreatingExampleRepository = true
        }
        // Dropped by the guard: no state change, and `exampleRepository.create` is not asked again.
        await store.send(.createExampleRepositoryTapped)

        held.continuation.finish()
        await store.receive(\.repositoryOpened) { state in
            state.isCreatingExampleRepository = false
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(example)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)
        callCount.withValue { #expect($0 == 1) }
    }

    @Test("The example tip is up exactly while Recent is empty", .tags(.exampleRepository))
    func exampleTipTracksWhetherRecentIsEmpty() {
        let example = recorded(URL(filePath: "/demo/example", directoryHint: .isDirectory))
        emptyTheChooser()
        let empty = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }
        #expect(empty.state.exampleRepositoryTipIsUp)

        emptyTheChooser(with: [example])
        let withARow = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }
        #expect(withARow.state.exampleRepositoryTipIsUp == false)
    }

    @Test("A TipKit status change for either tip flips whether it is up", .tags(.exampleRepository))
    func chooserTipStatusChangeFlipsWhetherEachTipIsUp() async {
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }
        #expect(store.state.exampleRepositoryTipIsUp)

        await store.send(.chooserTipStatusChanged(.exampleRepository, isAvailable: false)) {
            $0.exampleRepositoryTipIsAvailable = false
        }
        #expect(store.state.exampleRepositoryTipIsUp == false)
        #expect(store.state.recentPlaceholder == .empty)

        await store.send(.chooserTipStatusChanged(.exampleRepository, isAvailable: true)) {
            $0.exampleRepositoryTipIsAvailable = true
        }
        #expect(store.state.exampleRepositoryTipIsUp)
    }

    @Test("Closing the token tip with no token drops the Your Turn group entirely", .tags(.tokenTip))
    func closingTheTokenTipWithNoTokenDropsTheGroup() async {
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { nil }
            $0.reviewRequests.ownPullRequests = { nil }
            $0.gitHubTokenStore.read = { nil }
        }

        // Before the search answers, Your Turn already shows a spinner, regardless of the token.
        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .refused }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .refused }
        #expect(store.state.showsYourTurnGroup)
        #expect(store.state.yourTurnPlaceholder == nil)

        await store.send(.chooserTipStatusChanged(.token, isAvailable: false)) {
            $0.tokenTipIsAvailable = false
        }
        #expect(store.state.showsYourTurnGroup == false)
    }

    @Test("The group is there with a spinner before the search answers", .tags(.reviewRequests))
    func theGroupHoldsItsPlaceWhileTheSearchIsOut() async throws {
        emptyTheChooser()
        let waiting = try waitingReview()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [waiting] }
            $0.answerOnTheDay(of: waiting)
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { nil }
        }

        // Before anything is sent: the chooser's first frame is drawn before `.chooserAppeared` is
        // handled, and a header that arrived a moment later would take the viewport down with it.
        #expect(store.state.isAskingForYourTurn)

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([waiting.dated()]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }

        #expect(store.state.reviewRequestRows.count == 1)
    }

    @Test("Asking again keeps the rows it already listed", .tags(.reviewRequests))
    func aReAskNeverBlanksTheGroup() async throws {
        emptyTheChooser()
        let waiting = try waitingReview()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [waiting] }
            $0.answerOnTheDay(of: waiting)
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserAppeared) { $0.showsTokenTip = true }
        await store.receive(\.fullSweepRequested) { $0.$hasSweptFullStore.withLock { $0 = true } }
        await store.receive(\.reviewRequestsResponse) { $0.reviewRequests = .answered([waiting.dated()]) }
        await store.receive(\.ownPullRequestsResponse) { $0.ownPullRequests = .answered([]) }

        // ⌘R and every window activation send this again; the rows stay up while the answer is out —
        // and the full-store sweep does not run a second time within the same process.
        await store.send(.chooserAppeared)
        await store.receive(\.fullSweepRequested)
        #expect(store.state.reviewRequestRows.count == 1)
        await store.receive(\.reviewRequestsResponse)
        await store.receive(\.ownPullRequestsResponse)
    }

    @Test("A second chooserAppeared racing the first still lets the full sweep run exactly once", .tags(.staleRecentRows))
    func aRacingSecondChooserAppearedStillSweepsOnce() async {
        // Held open, so the second `chooserAppeared` genuinely arrives while the first's own
        // effect is still out at `reviewRequests.reviewRequests()` — an endpoint that answered at once
        // would let the first effect finish before the second could race it, and the case would
        // prove nothing (issue #118 re-check).
        let held = AsyncStream<Void>.makeStream()
        let sweepCount = LockIsolated(0)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants.allStoredGrants = {
                sweepCount.withValue { $0 += 1 }
                return []
            }
            $0.workingTreeGrants.sweep = { _ in [] }
            $0.reviewRequests.reviewRequests = {
                for await _ in held.stream { break }
                return []
            }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        }
        store.exhaustivity = .off

        await store.send(.chooserAppeared)
        // Only what is already queued: `fullSweepRequested` (and the sweep it starts) settle here
        // without waiting on the held `reviewRequests` call.
        await store.skipReceivedActions(strict: false)
        // The race: a second activation while the first is still out. It cancels the first's own
        // `CancelID.chooser` effect — the held call above never resumes on that side — but the
        // full sweep, sent as its own action under its own `CancelID.fullSweep`, is untouched by
        // that cancellation.
        await store.send(.chooserAppeared)
        held.continuation.finish()
        await store.skipReceivedActions(strict: false)

        #expect(store.state.hasSweptFullStore)
        sweepCount.withValue { #expect($0 == 1) }
    }

    @Test("Picking a waiting review opens it through the door that checks for a token", .tags(.reviewRequests))
    func aWaitingRowGoesThroughTheTokenCheck() async throws {
        emptyTheChooser()
        let waiting = try waitingReview()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
            $0.gitHubTokenStore.read = { nil }
        }

        // The section can only be there with a token — but the token can be gone by the time a row
        // is picked, and a row is an address, which proves nothing about a credential.
        await store.send(.chooserRowOpened(.request(waiting.url)))
        await store.receive(\.pullRequestOpened) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: waiting.url)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable)
    }

    @Test("A waiting review that is opened becomes a recent one", .tags(.reviewRequests))
    func aWaitingRowOpensAndIsRemembered() async throws {
        emptyTheChooser()
        let waiting = try waitingReview()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }

        await store.send(.chooserRowOpened(.request(waiting.url))) {
            // The chooser's list is shared across every window, so it settles as the row is picked
            // rather than with the review that follows.
            $0.$recentReviews.withLock { $0 = [.pullRequest(waiting.url, at: openedAt)] }
        }
        // The one door: the same action `--pr`, ⇧⌘O and a recent pull-request row arrive at, so the
        // review is recorded below the section it was picked from rather than by a second path.
        await store.receive(\.pullRequestOpened)
        await store.receive(\.delegate.openPullRequest, waiting.url)

        #expect(store.state.recentContents.map(\.row.label) == ["review#41"])
    }

    @Test("A recent row picked from the same list still opens the way it always did", .tags(.reviewRequests))
    func aRecentRowStillOpens() async {
        let pullRequest = DemoRepository.pullRequestURL
        let row = RecentReview.pullRequest(pullRequest, at: openedAt)
        emptyTheChooser(with: [row])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserRowOpened(.recent(row.id)))
        await store.receive(\.recentReviewOpened)
        await store.receive(\.pullRequestOpened) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable)
    }

    // MARK: - Chooser keys (issue #172)

    @Test(
        "Entering the chooser selects its top row, and the row a group lands above it takes over",
        .tags(.chooserKeys)
    )
    func enteringSelectsTheTopRow() async throws {
        let first = recorded(URL(filePath: "/demo/first", directoryHint: .isDirectory))
        let second = recorded(URL(filePath: "/demo/second", directoryHint: .isDirectory))
        emptyTheChooser(with: [first, second])
        let waiting = try waitingReview()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [waiting] }
            $0.answerOnTheDay(of: waiting)
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { nil }
        }
        store.exhaustivity = .off

        await store.send(.chooserEntered)
        #expect(store.state.highlightedChooserRow == .recent(first.id))
        await store.skipReceivedActions(strict: false)

        #expect(store.state.reviewRequestRows.isEmpty == false)
        #expect(store.state.highlightedChooserRow == .request(waiting.url))
    }

    @Test(
        "Entering with nothing under Recent selects the first row the host answers with",
        .tags(.chooserKeys)
    )
    func enteringWithNoRecentSelectsTheFirstAnsweredRow() async throws {
        emptyTheChooser()
        let waiting = try waitingReview()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [waiting] }
            $0.answerOnTheDay(of: waiting)
            $0.reviewRequests.ownPullRequests = { [] }
            $0.reviewRequests.states = { _ in [:] }
            $0.gitHubTokenStore.read = { nil }
        }
        store.exhaustivity = .off

        await store.send(.chooserEntered)
        await store.skipReceivedActions(strict: false)
        #expect(store.state.highlightedChooserRow == .request(waiting.url))
    }

    @Test("A row the reviewer moved to keeps the selection when a group lands above it", .tags(.chooserKeys))
    func aMovedSelectionStaysWhenAGroupLands() async throws {
        let first = recorded(URL(filePath: "/demo/first", directoryHint: .isDirectory))
        let second = recorded(URL(filePath: "/demo/second", directoryHint: .isDirectory))
        emptyTheChooser(with: [first, second])
        let waiting = try waitingReview()
        var state = LaunchFeature.State()
        state.chooserSelection = .recent(second.id)
        let store = TestStore(initialState: state) {
            LaunchFeature()
        } withDependencies: {
            $0.answerOnTheDay(of: waiting)
        }

        await store.send(.reviewRequestsResponse([waiting])) {
            $0.reviewRequests = .answered([waiting.dated()])
        }
        #expect(store.state.highlightedChooserRow == .recent(second.id))
    }

    @Test("j and k step across the review-requests/recent boundary and stop at both ends", .tags(.chooserKeys))
    func motionStepsAcrossTheGroupBoundary() async throws {
        let recent = recorded(URL(filePath: "/demo/repo", directoryHint: .isDirectory))
        emptyTheChooser(with: [recent])
        let waiting = try waitingReview()
        var state = LaunchFeature.State()
        state.reviewRequests = .answered([waiting.dated()])
        state.chooserSelection = .recent(recent.id)
        let store = TestStore(initialState: state) { LaunchFeature() }

        // Two rows total, the waiting one above the recent one.
        #expect(store.state.chooserSelection == .recent(recent.id))

        await store.send(.chooserKeyPressed(KeyInput(.k))) {
            $0.chooserSelection = .request(waiting.url)
        }
        // Nothing above the first row: `k` again stays put rather than wrapping.
        await store.send(.chooserKeyPressed(KeyInput(.k)))
        await store.send(.chooserKeyPressed(KeyInput(.j))) {
            $0.chooserSelection = .recent(recent.id)
        }
        // Nothing past the last row either.
        await store.send(.chooserKeyPressed(KeyInput(.j)))
    }

    @Test("The arrows reach the same two motions as j and k", .tags(.chooserKeys))
    func arrowsMatchJAndK() async {
        let first = recorded(URL(filePath: "/demo/first", directoryHint: .isDirectory))
        let second = recorded(URL(filePath: "/demo/second", directoryHint: .isDirectory))
        emptyTheChooser(with: [first, second])
        var state = LaunchFeature.State()
        state.chooserSelection = .recent(first.id)
        let store = TestStore(initialState: state) { LaunchFeature() }

        await store.send(.chooserKeyPressed(KeyInput(.downArrow))) {
            $0.chooserSelection = .recent(second.id)
        }
        await store.send(.chooserKeyPressed(KeyInput(.upArrow))) {
            $0.chooserSelection = .recent(first.id)
        }
    }

    @Test("l opens the highlighted recent working-tree row through the same door a click uses", .tags(.chooserKeys))
    func descendOpensARecentWorkingTreeRow() async throws {
        let recent = recorded(URL(filePath: "/demo/repo", directoryHint: .isDirectory))
        emptyTheChooser(with: [recent])
        var state = LaunchFeature.State()
        state.chooserSelection = .recent(recent.id)
        let store = TestStore(initialState: state) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        store.exhaustivity = .off

        await store.send(.chooserKeyPressed(KeyInput(.l)))
        await store.receive(\.chooserRowOpened, .recent(recent.id))
        await store.skipReceivedActions(strict: false)
    }

    @Test("l on a recent pull-request row reaches the same door Return uses today", .tags(.chooserKeys))
    func descendOpensARecentPullRequestRow() async {
        let pullRequest = DemoRepository.pullRequestURL
        let row = RecentReview.pullRequest(pullRequest, at: openedAt)
        emptyTheChooser(with: [row])
        var state = LaunchFeature.State()
        state.chooserSelection = .recent(row.id)
        let store = TestStore(initialState: state) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.chooserKeyPressed(KeyInput(.l)))
        await store.receive(\.chooserRowOpened, .recent(row.id))
        await store.receive(\.recentReviewOpened)
        await store.receive(\.pullRequestOpened) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable)
    }

    @Test("l with nothing selected does nothing", .tags(.chooserKeys))
    func descendWithNoSelectionDoesNothing() async {
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await store.send(.chooserKeyPressed(KeyInput(.l)))
    }

    @Test("h and the left arrow change nothing and open nothing — the chooser is the outermost ring", .tags(.chooserKeys))
    func ascendDoesNothing() async {
        let recent = recorded(URL(filePath: "/demo/repo", directoryHint: .isDirectory))
        emptyTheChooser(with: [recent])
        var state = LaunchFeature.State()
        state.chooserSelection = .recent(recent.id)
        let store = TestStore(initialState: state) { LaunchFeature() }

        await store.send(.chooserKeyPressed(KeyInput(.h)))
        await store.send(.chooserKeyPressed(KeyInput(.leftArrow)))
    }

    @Test("Every key is inert while one of the chooser's cards is up", .tags(.chooserKeys))
    func keysAreInertUnderACard() {
        var state = LaunchFeature.State()
        state.openPrompt = LaunchFeature.OpenPullRequestPrompt()

        #expect(state.handles(KeyInput(.j)) == false)
    }

    @Test("chooserAppeared alone — ⌘R, or a window coming forward — does not move the selection", .tags(.chooserKeys))
    func chooserAppearedAloneLeavesSelectionAlone() async {
        let recent = recorded(URL(filePath: "/demo/repo", directoryHint: .isDirectory))
        emptyTheChooser(with: [recent])
        var state = LaunchFeature.State()
        state.chooserSelection = .recent(recent.id)
        let store = TestStore(initialState: state) {
            LaunchFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore.read = { nil }
        }
        store.exhaustivity = .off

        await store.send(.chooserAppeared)
        await store.skipReceivedActions(strict: false)

        #expect(store.state.chooserSelection == .recent(recent.id))
    }

    // MARK: - Pull requests

    @Test("A pull request row goes back through the token check", .tags(.recentReviews))
    func aPullRequestRowChecksForATokenAgain() async {
        let pullRequest = DemoRepository.pullRequestURL
        let row = RecentReview.pullRequest(pullRequest, at: openedAt)
        emptyTheChooser(with: [row])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
            $0.gitHubTokenStore.read = { nil }
        }

        // A row is an address, and an address proves nothing about a credential: picking one takes
        // the same door ⇧⌘O does, so the prompt still stands between it and the review.
        await store.send(.recentReviewOpened(row.id))
        await store.receive(\.pullRequestOpened) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable)
    }

    @Test("A pull request with no token asks for one, and saving it tells the door")
    func aMissingTokenAsksForOne() async {
        let saved = LockIsolated<[String]>([])
        let pullRequest = DemoRepository.pullRequestURL
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
            $0.gitHubTokenStore.read = { saved.value.last }
            $0.gitHubTokenStore.save = { token in saved.withValue { $0.append(token) } }
            $0.date = .constant(openedAt)
        }

        await store.send(.pullRequestOpened(pullRequest)) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        // No `gh` on this machine, so the card is the one that asks for a pasted token (ADR-012).
        await store.receive(\.tokenPrompt.gitHubCLIAvailable)
        #expect(store.state.tokenPrompt?.canUseGitHubCLI == false)

        await store.send(.tokenPrompt(.tokenChanged(" ghp_pasted\n"))) { $0.tokenPrompt?.token = " ghp_pasted\n" }
        // A shared-state change is asserted on the `send` that starts the transaction, never on a
        // later `receive`: `@Shared` is not part of the per-action state snapshot, so the tracker
        // attributes the write to the whole cascade this send sets off, not to `.pullRequestOpened`
        // specifically.
        await store.send(.tokenPrompt(.saveTapped)) {
            $0.$recentReviews.withLock { $0 = [.pullRequest(pullRequest, at: openedAt)] }
        }
        await store.receive(\.tokenPrompt.delegate.saved, pullRequest) {
            $0.tokenPrompt = nil
        }
        await store.receive(\.pullRequestOpened)
        await store.receive(\.delegate.openPullRequest, pullRequest)

        // Trimmed: a token is routinely pasted out of a file, and a trailing newline would be
        // sent as part of the credential and refused.
        #expect(saved.value == ["ghp_pasted"])
    }

    @Test("An empty stored token asks for one, as the MCP router tells Claude Code it will")
    func anEmptyTokenAsksForOne() async {
        let pullRequest = DemoRepository.pullRequestURL
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
            $0.gitHubTokenStore.read = { "" }
            $0.date = .constant(openedAt)
        }

        await store.send(.pullRequestOpened(pullRequest)) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable)
    }

    @Test("A refused token raises the prompt again, and saving one reopens the review", .tags(.tokenReplacement))
    func aRefusedTokenAsksForAnotherOne() async {
        let saved = LockIsolated<[String]>([])
        let pullRequest = DemoRepository.pullRequestURL
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
            $0.gitHubTokenStore.read = { saved.value.last }
            $0.gitHubTokenStore.save = { token in saved.withValue { $0.append(token) } }
            $0.date = .constant(openedAt)
        }

        await store.send(.tokenRefused(pullRequest: pullRequest)) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable)

        await store.send(.tokenPrompt(.tokenChanged("ghp_replacement"))) {
            $0.tokenPrompt?.token = "ghp_replacement"
        }
        await store.send(.tokenPrompt(.saveTapped)) {
            $0.$recentReviews.withLock { $0 = [.pullRequest(pullRequest, at: openedAt)] }
        }
        await store.receive(\.tokenPrompt.delegate.saved) { $0.tokenPrompt = nil }
        // Back through the door, which finds the token just saved and opens the review with it —
        // the reload is what the reviewer asked for by replacing the credential.
        await store.receive(\.pullRequestOpened)
        await store.receive(\.delegate.openPullRequest, pullRequest)
    }

    @Test("A second refusal while the prompt is up leaves the half-typed token alone", .tags(.tokenReplacement))
    func aSecondRefusalDoesNotReseatThePrompt() async {
        let pullRequest = DemoRepository.pullRequestURL
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { false }
        }

        await store.send(.tokenRefused(pullRequest: pullRequest)) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable)
        await store.send(.tokenPrompt(.tokenChanged("ghp_half"))) { $0.tokenPrompt?.token = "ghp_half" }

        // The poll behind the prompt refuses again fifteen seconds later. Nothing moves:
        // exhaustivity is what proves the prompt was not re-seated over the reviewer's hands.
        await store.send(.tokenRefused(pullRequest: pullRequest))

        #expect(store.state.tokenPrompt?.token == "ghp_half")
    }

    @Test("Set Up a Token… leaves Accounts as the settings section", .tags(.tokenReplacement))
    func settingUpATokenSelectsAccounts() async {
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        #expect(store.state.selectedSectionID == SettingsSection.general.rawValue)

        await store.send(.setUpTokenTapped) {
            $0.$selectedSectionID.withLock { $0 = SettingsSection.accounts.rawValue }
        }
    }

    @Test("A --pr the shell could not resolve lands on the start screen, visibly")
    func aFailedLaunchResolutionShowsWhy() async {
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }

        // An explicit ask fails visibly where the automatic resume used to fail silently.
        await store.send(.pullRequestLaunchFailed("‘nonsense’ is not a pull request.")) {
            $0.launchFailure = "‘nonsense’ is not a pull request."
        }

        // The next successful open supersedes the complaint.
        await store.send(.pullRequestOpened(DemoRepository.pullRequestURL)) {
            $0.launchFailure = nil
            $0.$recentReviews.withLock { $0 = [.pullRequest(DemoRepository.pullRequestURL, at: openedAt)] }
        }
        await store.receive(\.delegate.openPullRequest)
    }

    @Test("A machine with gh is offered its token, and that token reaches the door", .tags(.ghTokenHandover))
    func theGitHubCLITokenReachesTheDoor() async {
        emptyTheChooser(with: [.pullRequest(DemoRepository.pullRequestURL, at: openedAt)])
        let saved = LockIsolated<[String]>([])
        let pullRequest = DemoRepository.pullRequestURL
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { true }
            $0.gitHubCLI.token = { "gho_from_the_cli\n" }
            $0.gitHubTokenStore.read = { saved.value.last }
            $0.gitHubTokenStore.save = { token in saved.withValue { $0.append(token) } }
            $0.date = .constant(openedAt)
        }

        await store.send(.pullRequestOpened(pullRequest)) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable) { $0.tokenPrompt?.canUseGitHubCLI = true }

        // Through the field a pasted token lands in, and out through the door that one leaves by.
        await store.send(.tokenPrompt(.gitHubCLITokenRequested))
        await store.receive(\.tokenPrompt.tokenChanged) { $0.tokenPrompt?.token = "gho_from_the_cli\n" }
        await store.receive(\.tokenPrompt.saveTapped)
        await store.receive(\.tokenPrompt.delegate.saved, pullRequest) { $0.tokenPrompt = nil }
        await store.receive(\.pullRequestOpened)
        await store.receive(\.delegate.openPullRequest, pullRequest)

        #expect(saved.value == ["gho_from_the_cli"])
    }

    // MARK: - The front door

    @Test("What is typed into the ⇧⌘O dialog opens that pull request", .tags(.openPullRequestPrompt))
    func theOpenDialogOpensAPullRequest() async {
        let pullRequest = DemoRepository.pullRequestURL
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }

        await store.send(.openPullRequestTapped) {
            $0.openPrompt = LaunchFeature.OpenPullRequestPrompt()
        }
        await store.send(.openInputChanged("JulianKahnert/CodeReview#42")) {
            $0.openPrompt?.input = "JulianKahnert/CodeReview#42"
        }
        #expect(store.state.openPrompt?.canConfirm == true)
        #expect(store.state.openPrompt?.isUnaddressed == false)

        // The one door, again: the dialog decides nothing about tokens or reviews. The
        // shared-state change is asserted here, on the send that starts the cascade, rather than
        // on the `.pullRequestOpened` receive below it: see the note in `aMissingTokenAsksForOne`.
        await store.send(.openConfirmed) {
            $0.openPrompt = nil
            $0.$recentReviews.withLock { $0 = [.pullRequest(pullRequest, at: openedAt)] }
        }
        await store.receive(\.pullRequestOpened)
        await store.receive(\.delegate.openPullRequest, pullRequest)
    }

    @Test("The address copied out of the browser is the dialog's other form")
    func theOpenDialogTakesAURL() async {
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await store.send(.openPullRequestTapped) {
            $0.openPrompt = LaunchFeature.OpenPullRequestPrompt()
        }
        await store.send(.openInputChanged("https://github.com/JulianKahnert/CodeReview/pull/42/files")) {
            $0.openPrompt?.input = "https://github.com/JulianKahnert/CodeReview/pull/42/files"
        }

        // The tab GitHub was on is not part of the identity.
        #expect(store.state.openPrompt?.parsedPullRequest == DemoRepository.pullRequestURL)
    }

    @Test("A field that addresses nothing keeps the dialog up, and confirming does nothing")
    func theOpenDialogRefusesWhatItCannotOpen() async {
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await store.send(.openPullRequestTapped) {
            $0.openPrompt = LaunchFeature.OpenPullRequestPrompt()
        }
        // An empty field is not a complaint: "you have typed nothing yet" says nothing.
        #expect(store.state.openPrompt?.isUnaddressed == false)

        await store.send(.openInputChanged("JulianKahnert/CodeReview 42")) {
            $0.openPrompt?.input = "JulianKahnert/CodeReview 42"
        }
        #expect(store.state.openPrompt?.isUnaddressed == true)
        #expect(store.state.openPrompt?.canConfirm == false)

        // Nothing to open, and the hint is already up: confirming has nothing to add.
        await store.send(.openConfirmed)
        #expect(store.state.openPrompt != nil)

        await store.send(.openDismissed) { $0.openPrompt = nil }
    }

    @Test("Asking for the ⇧⌘O dialog again keeps what was typed into it")
    func reopeningTheDialogKeepsWhatWasTyped() async {
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await store.send(.openPullRequestTapped) {
            $0.openPrompt = LaunchFeature.OpenPullRequestPrompt()
        }
        await store.send(.openInputChanged("JulianKahnert/CodeRev")) {
            $0.openPrompt?.input = "JulianKahnert/CodeRev"
        }
        // macOS brings an open dialog forward rather than starting it over; re-seating the
        // prompt here would silently discard a half-typed address.
        await store.send(.openPullRequestTapped)
        #expect(store.state.openPrompt?.input == "JulianKahnert/CodeRev")
    }

    @Test("A gh token that arrives after its prompt is gone reaches no later prompt")
    func aDismissedPromptTakesItsGitHubCLIEffectWithIt() async {
        let clock = TestClock()
        let pullRequest = DemoRepository.pullRequestURL
        // `save` is left unimplemented, so a stale token submitting itself fails this loudly.
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubCLI.probe = { true }
            $0.gitHubCLI.token = {
                try await clock.sleep(for: .seconds(1))
                return "gho_too_late"
            }
            $0.gitHubTokenStore.read = { nil }
        }

        await store.send(.pullRequestOpened(pullRequest)) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable) { $0.tokenPrompt?.canUseGitHubCLI = true }
        await store.send(.tokenPrompt(.gitHubCLITokenRequested))

        // Cancelled with the prompt that started it: `gh` is a process, and a slow one can still
        // be running when the reviewer gives up on it. `.ifLet` is what enforces it now: the effect
        // was wrapped under this prompt's own identity, and nil-ing the state cancels it (decision
        // 133), which is what the explicit `.cancel(id:)` this replaced used to do by hand.
        await store.send(.tokenPrompt(.cancelTapped))
        await store.receive(\.tokenPrompt.delegate.dismissed) { $0.tokenPrompt = nil }
        await store.send(.pullRequestOpened(pullRequest)) {
            $0.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.tokenPrompt.appeared)
        await store.receive(\.tokenPrompt.gitHubCLIAvailable) { $0.tokenPrompt?.canUseGitHubCLI = true }

        // Nothing arrives: without the cancellation the answer would fill this prompt and submit
        // it, opening a review nobody asked for — exhaustivity is what proves it does not.
        await clock.advance(by: .seconds(1))
        #expect(store.state.tokenPrompt?.token.isEmpty == true)
    }

    // MARK: - The grant (issue #48)

    @Test("A folder inside a repository asks once for the toplevel the review needs", .tags(.repositoryGrant))
    func aChoiceBelowTheRootAsksForTheRoot() async {
        let root = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let chosen = root.appending(path: "Sources", directoryHint: .isDirectory)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(walk: { $0 == chosen ? .needsRootAbove(at: root) : nil })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        // Nothing opens on the first choice: a grant to the subtree would deny the review the
        // toplevel every path in the diff is relative to. The card says so; the panel waits.
        await store.send(.repositoryOpened(chosen))
        await store.receive(\.repositoryGrantResponse) {
            $0.rootPrompt = LaunchFeature.RepositoryRootPrompt(chosen: chosen, needed: .theRootAbove(root))
        }
        #expect(store.state.rootPanel == nil)

        await store.send(.repositoryRootConfirmed) {
            $0.rootPrompt = nil
            $0.rootPanel = LaunchFeature.RepositoryRootPrompt(chosen: chosen, needed: .theRootAbove(root))
        }

        // One click, and the delegate fires on the grant that covers it — the row carries that
        // grant, so opening it from the chooser never asks again.
        await store.send(.repositoryRootGranted(root)) { state in
            state.rootPanel = nil
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(root)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)
    }

    @Test("A card that is cancelled leaves the app where it was, and opens no panel", .tags(.repositoryGrant))
    func decliningTheSecondPanelOpensNothing() async {
        let root = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let chosen = root.appending(path: "Sources", directoryHint: .isDirectory)
        emptyTheChooser()
        // `hold` is left unimplemented, so a grant taken without one being given fails loudly.
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants.grant = { _, _ in .needsRootAbove(at: root) }
        }

        await store.send(.repositoryOpened(chosen))
        await store.receive(\.repositoryGrantResponse) {
            $0.rootPrompt = LaunchFeature.RepositoryRootPrompt(chosen: chosen, needed: .theRootAbove(root))
        }
        await store.send(.repositoryRootDeclined) { $0.rootPrompt = nil }

        // Nothing moves: no panel ever ran, because nothing was ever handed to the shell.
        #expect(store.state.rootPanel == nil)
        #expect(store.state.recentReviews.isEmpty)
    }

    @Test("A repository that carries its own root asks nothing at all", .tags(.repositoryGrant))
    func anOrdinaryRepositoryShowsNoCardAndNoPanel() async {
        let repository = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        emptyTheChooser()
        // `grantStillNeeded` answers `nil`, which is the ordinary case: the grant reaches
        // everything the review reads.
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.repositoryOpened(repository)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(repository)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)

        // Neither layer of the ask appears: the door simply opens, which is the whole of the
        // common path and the one this card must not get in the way of.
        #expect(store.state.rootPrompt == nil)
        #expect(store.state.rootPanel == nil)
    }

    @Test("A folder the system will not grant at all is reported, not silently dropped", .tags(.repositoryGrant))
    func aRefusedGrantIsReported() async {
        let repository = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants.grant = { _, _ in .refused }
        }

        await store.send(.repositoryOpened(repository))
        await store.receive(\.repositoryGrantResponse) {
            $0.launchFailure = "That folder could not be granted."
        }

        // Refused, not merely unresolved: nothing was recorded, and nothing opened.
        #expect(store.state.recentReviews.isEmpty)
    }

    // MARK: - A worktree's second grant (issue #48)

    @Test(
        "A worktree asks for the repository its git data lives in, and still opens at the worktree",
        .tags(.linkedWorktree)
    )
    func aWorktreeAsksForItsMainRepository() async {
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        let heldGrants = LockIsolated<[URL]>([])
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(
                walk: { $0 == worktree ? .needsMainRepository(at: main) : nil },
                held: { url in heldGrants.withValue { $0.append(url) } }
            )
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        // Nothing opens on the choice alone: the worktree's `.git` is a pointer into a repository
        // the grant does not reach, and the review would be denied its own history. The card says
        // which repository is meant before the panel asks for it.
        await store.send(.repositoryOpened(worktree))
        await store.receive(\.repositoryGrantResponse) {
            $0.rootPrompt = LaunchFeature.RepositoryRootPrompt(chosen: worktree, needed: .theMainRepository(main))
        }
        #expect(store.state.rootPanel == nil)

        await store.send(.repositoryRootConfirmed) {
            $0.rootPrompt = nil
            $0.rootPanel = LaunchFeature.RepositoryRootPrompt(chosen: worktree, needed: .theMainRepository(main))
        }

        await store.send(.repositoryRootGranted(main)) { state in
            state.rootPanel = nil
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(worktree, supporting: main)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)

        // Both folders are held, because the review reads across the two — and what is held is the
        // *worktree*, which is the whole difference from a chosen subdirectory.
        heldGrants.withValue { #expect($0 == [worktree, main]) }
    }

    @Test("A worktree's second panel, cancelled, opens nothing", .tags(.linkedWorktree))
    func decliningAWorktreesSecondPanelOpensNothing() async {
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        // `hold` is left unimplemented, so a grant taken without one being given fails loudly.
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants.grant = { _, _ in .needsMainRepository(at: main) }
        }

        await store.send(.repositoryOpened(worktree))
        await store.receive(\.repositoryGrantResponse) {
            $0.rootPrompt = LaunchFeature.RepositoryRootPrompt(chosen: worktree, needed: .theMainRepository(main))
        }
        // Refused at the panel this time rather than at the card, which is the same refusal: one
        // action clears whichever of the two the reviewer was looking at.
        await store.send(.repositoryRootConfirmed) {
            $0.rootPrompt = nil
            $0.rootPanel = LaunchFeature.RepositoryRootPrompt(chosen: worktree, needed: .theMainRepository(main))
        }
        await store.send(.repositoryRootDeclined) { $0.rootPanel = nil }

        #expect(store.state.recentReviews.isEmpty)
    }

    @Test("A worktree row opens from both grants, and asks nothing", .tags(.linkedWorktree))
    func aWorktreeRowOpensFromBothGrants() async {
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let row = recorded(worktree, supporting: main)
        emptyTheChooser(with: [row])

        // The walk is left unimplemented: a row that asked again would be the panel the second
        // bookmark it carries exists to spare the reviewer.
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }

        await store.send(.recentReviewOpened(row.id))
        await store.receive(\.delegate.openWorkingTree)
    }

    @Test("A worktree already granted opens straight from the terminal", .tags(.linkedWorktree))
    func aGrantedWorktreeOpensStraightFromTheTerminal() async {
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let grant = WorkingTreeGrants.grantForTesting(worktree, supporting: main)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(walk: { $0 == worktree ? .granted(grant) : nil })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        // `codereview .` on a worktree the store already covers: no card, no panel, straight through.
        await store.send(.repositoryOpened(worktree)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(worktree, supporting: main)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)

        #expect(store.state.rootPrompt == nil)
        #expect(store.state.rootPanel == nil)
    }

    @Test("A subdirectory already granted through its root is labelled by the repository", .tags(.repositoryGrant))
    func aSubdirectoryAlreadyGrantedIsLabelledByTheRepository() async {
        let root = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let nested = URL(filePath: "/demo/CodeReview/Sources", directoryHint: .isDirectory)
        let rootGrant = WorkingTreeGrants.grantForTesting(root)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(walk: { $0 == nested ? .granted(rootGrant) : nil })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        // ⌘O on a subdirectory the store already resolves to its root: the row is labelled by
        // the repository the grant addresses, not by the subdirectory that was chosen.
        await store.send(.repositoryOpened(nested)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(root)] }
            }
        }
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)
    }

    // MARK: - A folder handed over from outside (issue #131)

    @Test("A folder handed over from outside opens it", .tags(.terminalOpen))
    func aFolderHandedOverOpensIt() async {
        let folder = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let grant = WorkingTreeGrants.grantForTesting(folder)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(walk: { $0 == folder ? .granted(grant) : nil })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        // `onOpenURL` hands the folder to this action; it is only a door onto `repositoryOpened`,
        // and the grant this fixture scripts resolves inline — no real suspension for a later
        // `.receive` to hang the state change on.
        await store.send(.folderOpened(folder)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(folder)] }
            }
        }
        // Pinned: `folderOpened` adds an `Effect.send` hop, and the 1-second default is not
        // enough for it on a loaded machine — the suite runs its tests in parallel.
        await store.receive(\.repositoryOpened, timeout: .seconds(5))
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)
    }

    @Test("A pull request's address handed over from outside opens that review", .tags(.terminalOpen))
    func aPullRequestAddressHandedOverOpensIt() async {
        let pullRequest = DemoRepository.pullRequestURL
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }

        // The terminal alias and `open <url>` both arrive through here; the door behind it is the
        // one ⇧⌘O uses, so the token question and the chooser row are answered in one place.
        await store.send(.externalOpenReceived(pullRequest)) {
            $0.$recentReviews.withLock { $0 = [.pullRequest(pullRequest, at: openedAt)] }
        }
        await store.receive(\.pullRequestOpened, timeout: .seconds(5))
        await store.receive(\.delegate.openPullRequest, pullRequest)
    }

    @Test("A tab of the pull request, as GitHub's own links carry it, opens the same review", .tags(.terminalOpen))
    func aTabOfThePullRequestOpensIt() async throws {
        let files = try #require(URL(string: "https://github.com/octo/widget/pull/7/files"))
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }

        await store.send(.externalOpenReceived(files)) {
            $0.$recentReviews.withLock { $0 = [.pullRequest(files, at: openedAt)] }
        }
        await store.receive(\.pullRequestOpened, timeout: .seconds(5))
        await store.receive(\.delegate.openPullRequest, files)
    }

    @Test("A folder handed over through the same door still opens as a folder", .tags(.terminalOpen))
    func aFolderThroughTheSameDoor() async {
        let folder = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let grant = WorkingTreeGrants.grantForTesting(folder)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(walk: { $0 == folder ? .granted(grant) : nil })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.externalOpenReceived(folder)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(folder)] }
            }
        }
        await store.receive(\.folderOpened, timeout: .seconds(5))
        await store.receive(\.repositoryOpened, timeout: .seconds(5))
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)
    }

    @Test("An address that is not a pull request takes the folder path and is ignored there", .tags(.terminalOpen))
    func anotherAddressIsIgnored() async throws {
        let repository = try #require(URL(string: "https://github.com/octo/widget"))
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await store.send(.externalOpenReceived(repository))
        await store.receive(\.folderOpened)
    }

    @Test("A file handed over from outside is ignored", .tags(.terminalOpen))
    func aFileHandedOverIsIgnored() async {
        let file = URL(filePath: "/demo/repository/README.md", directoryHint: .notDirectory)
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await store.send(.folderOpened(file))
    }

    @Test("A folder handed over while a card is up still opens, and the card is left standing", .tags(.terminalOpen))
    func aFolderHandedOverWhileACardIsUpStillOpens() async {
        let folder = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let grant = WorkingTreeGrants.grantForTesting(folder)
        emptyTheChooser()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(walk: { $0 == folder ? .granted(grant) : nil })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.terminalCommandRequested) {
            $0.terminalPrompt = LaunchFeature.TerminalCommandPrompt()
        }

        // The grant this fixture scripts resolves inline, so the write lands with this send —
        // no real suspension for a later `.receive` to hang it on.
        await store.send(.folderOpened(folder)) { state in
            matchingGrants(dependencies) {
                state.$recentReviews.withLock { $0 = [recorded(folder)] }
            }
        }
        await store.receive(\.repositoryOpened, timeout: .seconds(5))
        await store.receive(\.repositoryGrantResponse)
        await store.receive(\.delegate.openWorkingTree)

        #expect(store.state.terminalPrompt != nil)
    }

    // MARK: - Copy Terminal Command… (issue #89)

    @Test("Requesting the card puts it up, and a second ask while it is up is a no-op", .tags(.terminalCommand))
    func requestingTheCardPutsItUp() async {
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await store.send(.terminalCommandRequested) {
            $0.terminalPrompt = LaunchFeature.TerminalCommandPrompt()
        }
        #expect(store.state.hasCardUp == true)

        // Already up: a second ⌘-menu ask brings nothing new, the same rule ⇧⌘O follows.
        await store.send(.terminalCommandRequested)
    }

    @Test("Copying writes exactly the alias, and the row acknowledges it", .tags(.terminalCommand))
    func copyingWritesTheAlias() async {
        let clock = TestClock()
        let written = LockIsolated<[String]>([])
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.continuousClock = clock
            $0.pasteboard.write = { text in written.withValue { $0.append(text) } }
        }

        await store.send(.terminalCommandRequested) {
            $0.terminalPrompt = LaunchFeature.TerminalCommandPrompt()
        }
        await store.send(.terminalCommandCopied) {
            $0.terminalPrompt?.didCopyCommand = true
        }

        #expect(written.value == [TerminalCommand.alias])

        // The token prompt's own duration (ADR-012): two copies in one app that acknowledged
        // themselves for different lengths of time would read as two different mechanisms.
        await clock.advance(by: .seconds(1.5))
        await store.receive(\.terminalCommandConfirmationFaded) {
            $0.terminalPrompt?.didCopyCommand = false
        }
    }

    @Test("Dismissing the card clears it", .tags(.terminalCommand))
    func dismissingClearsTheCard() async {
        let store = TestStore(initialState: LaunchFeature.State()) { LaunchFeature() }

        await store.send(.terminalCommandRequested) {
            $0.terminalPrompt = LaunchFeature.TerminalCommandPrompt()
        }
        await store.send(.terminalCommandDismissed) {
            $0.terminalPrompt = nil
        }
    }

    @Test("A worktree row whose second grant no longer resolves is dropped", .tags(.linkedWorktree))
    func aWorktreeRowWithAnUnresolvableSecondGrantIsDropped() async {
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let releasedGrants = LockIsolated<[URL]>([])
        let row = recorded(worktree, supporting: main)
        emptyTheChooser(with: [row])

        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(
                unresolvable: main,
                released: { url in releasedGrants.withValue { $0.append(url) } }
            )
        }

        // Half a worktree's grant is no grant: the review would open and fail on its first read, so
        // the row goes rather than the review — and this refusal is reported, because it was asked for.
        await store.send(.recentReviewOpened(row.id)) {
            $0.$recentReviews.withLock { $0 = [] }
            $0.launchFailure = "That repository could not be opened. It may have been moved or deleted."
        }
        // The worktree's own grant was taken before the second one was found wanting; it goes back
        // rather than staying held for a review that never opened.
        releasedGrants.withValue { #expect($0 == [worktree]) }
    }

    // MARK: - The clipboard offer (issue #101)

    @Test("A copied address is offered, and the host fills in the title and the state",
          .tags(.clipboardSuggestion))
    func aCopiedAddressIsOffered() async throws {
        emptyTheChooser()
        let locator = try gitHubLocator()
        let answer = Self.suggestedFacts
        let store = lookingAtTheClipboard(holding: locator.webURL.appending(path: "files"), answering: answer)

        await store.send(.clipboardLookRequested) {
            $0.$clipboardWatch.withLock { $0.lastLookedAt = Self.copiedOnce }
        }
        // `…/pull/41/files` and `…/pull/41` are one review, and only the locator says so.
        await store.receive(\.clipboardRead) {
            $0.suggestion = LaunchFeature.PullRequestSuggestion(locator: locator)
        }
        #expect(store.state.suggestion?.content
            == PullRequestSuggestionContent(address: "octo/review #41", title: nil, state: nil, isAwaitingTitle: true))

        await store.receive(\.suggestionFactsResponse) {
            $0.suggestion?.facts = answer
            $0.suggestion?.isAwaitingFacts = false
        }
        #expect(store.state.suggestion?.content
            == PullRequestSuggestionContent(
                address: "octo/review #41",
                title: "Widen the context around a change",
                state: .open
            ))
        #expect(store.state.hasCardUp)
    }

    @Test("A host that answers nothing leaves the address-only card standing",
          .tags(.clipboardSuggestion))
    func anUnansweredOfferKeepsItsAddress() async throws {
        emptyTheChooser()
        let locator = try gitHubLocator()
        let store = lookingAtTheClipboard(holding: locator.webURL, answering: nil)

        await store.send(.clipboardLookRequested) {
            $0.$clipboardWatch.withLock { $0.lastLookedAt = Self.copiedOnce }
        }
        await store.receive(\.clipboardRead) {
            $0.suggestion = LaunchFeature.PullRequestSuggestion(locator: locator)
        }
        await store.receive(\.suggestionFactsResponse) {
            $0.suggestion?.isAwaitingFacts = false
        }

        #expect(store.state.suggestion?.content
            == PullRequestSuggestionContent(address: "octo/review #41", title: nil, state: nil))
    }

    @Test("Confirming the offer goes through the one door a pull request opens by",
          .tags(.clipboardSuggestion))
    func confirmingOpensThePullRequest() async throws {
        emptyTheChooser()
        let locator = try gitHubLocator()
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.pasteboard.changeCount = { Self.copiedOnce }
            $0.pasteboard.webURL = { locator.webURL.appending(path: "commits") }
            $0.reviewRequests.facts = { _ in nil }
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }
        await raiseTheOffer(on: store)

        await store.send(.suggestionConfirmed) {
            $0.suggestion = nil
            // Shared across every window, so it settles as the offer is taken rather than with the
            // review that follows — the rule the chooser's own rows already follow.
            $0.$recentReviews.withLock { $0 = [.pullRequest(locator.webURL, at: openedAt)] }
        }

        // The canonical address, not the copied string — and through `pullRequestOpened`, which is
        // where the token question is answered for every way in.
        await store.receive(\.pullRequestOpened)
        await store.receive(\.delegate.openPullRequest, locator.webURL)
    }

    @Test("A dismissed offer is not made again until something else is copied",
          .tags(.clipboardSuggestion))
    func aDismissedOfferIsNotRepeated() async throws {
        emptyTheChooser()
        let store = lookingAtTheClipboard(holding: try gitHubLocator().webURL, answering: nil)
        await raiseTheOffer(on: store)

        await store.send(.suggestionDismissed) { $0.suggestion = nil }
        await store.send(.clipboardLookRequested)

        #expect(store.state.suggestion == nil)
    }

    @Test("An address that is not a pull request is no offer at all", .tags(.clipboardSuggestion))
    func aNonPullRequestAddressIsNoOffer() async throws {
        emptyTheChooser()
        let issue = try #require(URL(string: "https://github.com/octo/review/issues/7"))
        let store = lookingAtTheClipboard(holding: issue, answering: nil)

        await store.send(.clipboardLookRequested) {
            $0.$clipboardWatch.withLock { $0.lastLookedAt = Self.copiedOnce }
        }
        await store.receive(\.clipboardRead)

        #expect(store.state.suggestion == nil)
        #expect(store.state.hasCardUp == false)
    }

    @Test("A pull request a window is already reviewing is not offered", .tags(.clipboardSuggestion))
    func aReviewAlreadyOnScreenIsNotOffered() async throws {
        emptyTheChooser()
        let locator = try gitHubLocator()
        let store = lookingAtTheClipboard(holding: locator.webURL.appending(path: "files"), answering: nil)
        // `/files` on the clipboard while the plain address is open: one review, and the count
        // holds it under the canonical form.
        store.state.$reviewsOnScreen.withLock { $0.hold(.pullRequest(locator)) }

        await store.send(.clipboardLookRequested) {
            $0.$clipboardWatch.withLock { $0.lastLookedAt = Self.copiedOnce }
        }
        await store.receive(\.clipboardRead)

        #expect(store.state.suggestion == nil)
    }

    @Test("Activation with nothing newly copied looks no further than the change count",
          .tags(.clipboardSuggestion))
    func anUnchangedClipboardIsNotReadAgain() async throws {
        emptyTheChooser()
        let reads = LockIsolated(0)
        let pullRequest = try gitHubLocator().webURL
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.pasteboard.changeCount = { Self.copiedOnce }
            $0.pasteboard.webURL = {
                reads.withValue { $0 += 1 }
                return pullRequest
            }
            $0.reviewRequests.facts = { _ in nil }
        }
        await raiseTheOffer(on: store)
        await store.send(.suggestionDismissed) { $0.suggestion = nil }

        await store.send(.clipboardLookRequested)

        #expect(reads.value == 1)
    }

    @Test("A card already up means the clipboard is not looked at, and nothing is claimed",
          .tags(.clipboardSuggestion))
    func aCardAlreadyUpSuppressesTheLook() async throws {
        emptyTheChooser()
        let store = lookingAtTheClipboard(holding: try gitHubLocator().webURL, answering: nil)

        await store.send(.terminalCommandRequested) {
            $0.terminalPrompt = LaunchFeature.TerminalCommandPrompt()
        }
        await store.send(.clipboardLookRequested)

        // Nothing claimed, so the next activation asks again once this card is gone.
        #expect(store.state.clipboardWatch.lastLookedAt == 0)
    }

    @Test("Several windows answering one activation raise one card between them",
          .tags(.clipboardSuggestion))
    func onlyOneWindowRaisesTheCard() async throws {
        emptyTheChooser()
        let locator = try gitHubLocator()
        let first = lookingAtTheClipboard(holding: locator.webURL, answering: nil)
        let second = lookingAtTheClipboard(holding: locator.webURL, answering: nil)

        await first.send(.clipboardLookRequested) {
            $0.$clipboardWatch.withLock { $0.lastLookedAt = Self.copiedOnce }
        }
        await first.receive(\.clipboardRead) {
            $0.suggestion = LaunchFeature.PullRequestSuggestion(locator: locator)
        }
        await first.receive(\.suggestionFactsResponse) {
            $0.suggestion?.isAwaitingFacts = false
        }

        // The claim is written before the read suspends, so the second window returns at the guard.
        await second.send(.clipboardLookRequested)

        #expect(second.state.suggestion == nil)
    }

    @Test("The offer is not made at all while the switch is off", .tags(.clipboardWatchSetting))
    func theSwitchOffMeansNoLook() async throws {
        emptyTheChooser()
        @Shared(.appStorage(SettingsFeature.watchesClipboardKey)) var watchesClipboard = true
        $watchesClipboard.withLock { $0 = false }
        let store = lookingAtTheClipboard(holding: try gitHubLocator().webURL, answering: nil)

        await store.send(.clipboardLookRequested)

        #expect(store.state.suggestion == nil)
        // Nothing is claimed either, so switching it back on offers what is already copied.
        #expect(store.state.clipboardWatch.lastLookedAt == 0)
    }

    // MARK: - The clipboard offer's fixtures

    /// A live pasteboard's count is never zero, which is what makes the first activation look.
    nonisolated private static let copiedOnce = 7

    private static let suggestedFacts = PullRequestFacts(
        title: "Widen the context around a change",
        body: "",
        author: "octo",
        baseBranch: "main",
        headBranch: "widen-context",
        state: .open
    )

    /// A pasteboard holding `url`, and a host answering `answer` about whatever is offered.
    private func lookingAtTheClipboard(
        holding url: URL?,
        answering answer: PullRequestFacts?
    ) -> TestStoreOf<LaunchFeature> {
        TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        } withDependencies: {
            $0.pasteboard.changeCount = { Self.copiedOnce }
            $0.pasteboard.webURL = { url }
            $0.reviewRequests.facts = { _ in answer }
        }
    }

    /// The card up, without re-asserting the two hops the cases above already pin.
    private func raiseTheOffer(on store: TestStoreOf<LaunchFeature>) async {
        store.exhaustivity = .off
        await store.send(.clipboardLookRequested)
        await store.skipReceivedActions()
        store.exhaustivity = .on
    }
}
