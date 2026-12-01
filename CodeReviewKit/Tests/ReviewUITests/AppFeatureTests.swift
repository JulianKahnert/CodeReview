import ComposableArchitecture
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// `AppFeature` through its full composition: `LaunchFeature` resolves a door and delegates,
/// `AppFeature` installs the review. `LaunchFeatureTests` and `TokenPromptFeatureTests` cover each
/// door and the token prompt on their own; this is the handful of tests that prove the seam between
/// them — grants released on replace, the stored context threaded into a fresh review, activation
/// forwarded to whichever half of the screen is up.
///
/// `.dependencies` for the same reason `LaunchFeatureTests` carries it: `@Shared(.recentReviews)`
/// is one in-memory store for the whole process under test, not one per test, so two suites
/// running concurrently could otherwise reset or record through each other's rows.
@Suite("App feature", .dependencies { $0.mcpBridge = .previewValue })
@MainActor
struct AppFeatureTests {
    /// Written false before every test: `.loaded(_:)`'s own override does not survive an
    /// exhaustive `TestStore` comparison reliably under `.dependencies`, but a write here, ahead
    /// of the test body, does — `MarkAdvanceTests` is the suite that tests the switch itself.
    init() {
        resetMovesOnAfterMarking()
    }

    @Test("Opening a repository installs the review and starts loading it")
    func opensARepository() async {
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(.demoRepository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(.demoRepository)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(.demoRepository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.demoRepository)
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }
    }

    @Test("Opening a second repository loads that one, not the first")
    func opensASecondRepository() async {
        let first = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let second = URL(filePath: "/demo/second", directoryHint: .isDirectory)
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .perRepository { repository in
                repository == first
                    ? DemoRepository.mixedChanges.changedFiles
                    : DemoRepository.nestedFolders.changedFiles
            }
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }

        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(first)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(first)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(first) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(first)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        await store.send(.launch(.repositoryOpened(second)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(second), recorded(first)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(second) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(second)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.nestedFolders.changedFiles))
        }

        #expect(store.state.review?.files.contains { $0.path == "Package.swift" } == true)
    }

    @Test("Reopening the same repository reloads it rather than leaving it blank")
    func reopensTheSameRepository() async {
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        for _ in 0..<2 {
            await store.send(.launch(.repositoryOpened(.demoRepository)))
            await store.receive(\.launch.repositoryGrantResponse) { state in
                matchingGrants(dependencies) {
                    state.launch.$recentReviews.withLock { $0 = [recorded(.demoRepository)] }
                    // The same repository both times: holding its new grant and releasing its own
                    // old one nets to the same single count either way, which is the count
                    // deliberately not noticing a review replaced by itself (issue #101).
                    state.$reviewsOnScreen.withLock { $0 = onScreen(.demoRepository) }
                }
            }
            await store.receive(\.launch.delegate.openWorkingTree) { state in
                matchingGrants(dependencies) {
                    state.review = installed(.demoRepository)
                }
            }
            await store.receive(\.review.onTask) { $0.review?.isLoading = true }
            await store.receive(\.review.changedFilesResponse.success) {
                $0.review?.isLoading = false
                $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
            }
        }

        #expect(store.state.review?.files.count == 2)
    }

    @Test("A hand-opened repository that cannot be read still shows the error")
    func manuallyOpeningABadRepositoryShowsTheError() async {
        let error = ReviewError.notARepository(path: "/gone")
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(.demoRepository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(.demoRepository)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(.demoRepository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.demoRepository)
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        // Not a resume: the review stays, showing why it could not be read.
        await store.receive(\.review.changedFilesResponse.failure) {
            $0.review?.isLoading = false
            $0.review?.loadFailure = error.localizedDescription
        }
    }

    @Test("A row whose repository no longer reads as one says so, and stays open on it", .tags(.recentReviews))
    func openingARowThatCannotBeReadShowsTheError() async throws {
        let repository = try makeTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: repository) }
        let error = ReviewError.notARepository(path: "/gone")
        let releasedGrants = LockIsolated<[URL]>([])
        let row = recorded(repository)
        emptyTheChooser(with: [row])

        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
            $0.workingTreeGrants = .scripted(released: { url in releasedGrants.withValue { $0.append(url) } })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.recentReviewOpened(row.id))) {
            $0.$reviewsOnScreen.withLock { $0 = onScreen(repository) }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(repository)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        // The review stays, showing why it could not be read. This is what replaced the silent
        // fallback: nothing resumes on its own any more, so no failure has to be swallowed to keep
        // an error page off the first screen after launch.
        await store.receive(\.review.changedFilesResponse.failure) {
            $0.review?.isLoading = false
            $0.review?.loadFailure = error.localizedDescription
        }
        releasedGrants.withValue { #expect($0.isEmpty) }
    }

    // MARK: - Live updates

    @Test("Opening a second repository stops watching the first")
    func openingASecondRepositoryStopsWatchingTheFirst() async {
        let first = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let second = URL(filePath: "/demo/second", directoryHint: .isDirectory)
        let stoppedWatchingFirst = LockIsolated(false)
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter.changedFiles = { _, _, _ in ChangeSet(files: []) }
            $0.reviewAdapter.changes = { review, _, _ in
                AsyncStream { continuation in
                    continuation.yield(.success(ChangeSet(files: [])))
                    // The first repository is watched indefinitely, exactly as
                    // a working tree is watched: only cancellation can end it.
                    guard review == .workingTree(WorkingTreeGrants.grantForTesting(first)) else {
                        return continuation.finish()
                    }
                    continuation.onTermination = { _ in stoppedWatchingFirst.setValue(true) }
                }
            }
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(first)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(first)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(first) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(first)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: []))
        }

        await store.send(.launch(.repositoryOpened(second)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(second), recorded(first)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(second) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(second)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: []))
        }

        stoppedWatchingFirst.withValue { #expect($0 == true) }
    }

    @Test("Bringing the app forward re-checks the open repository, silently")
    func activationRechecksTheRepository() async {
        // A row nothing opened this session, so its grant answers to no window sweep — only the
        // once-per-process store-wide one, triggered by this very activation, ever reaches it.
        let dead = URL(filePath: "/demo/dead", directoryHint: .isDirectory)
        emptyTheChooser(with: [recorded(dead)])
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted(unresolvable: dead)
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(.demoRepository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(.demoRepository), recorded(dead)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(.demoRepository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.demoRepository)
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        // Three independent bare sends — the re-read, the clipboard look, the once-per-process
        // sweep — race each other with no ordering between them; only their sum is worth pinning
        // down.
        store.exhaustivity = .off
        await store.send(.windowBecameKey)
        await store.receive(\.review.changedFilesResponse.success)

        #expect(store.state.launch.hasSweptFullStore)
        // The dead row is gone, not merely flagged: the store-wide sweep this activation ran
        // reaches every grant the window's own short list does not (ADR-011), and drops it from
        // the chooser the same way a window-sweep-found one is dropped.
        matchingGrants(dependencies) {
            #expect(store.state.launch.recentReviews == [recorded(.demoRepository)])
        }
    }

    @Test("A review opens at the context size an earlier one was left at")
    func opensAtTheStoredContextSize() async {
        @Shared(.appStorage("diffContextLines")) var storedContextLines: Int?
        $storedContextLines.withLock { $0 = 10 }

        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(.demoRepository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(.demoRepository)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(.demoRepository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.demoRepository, context: .lines(10))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles(at: .lines(10))))
        }
    }

    @Test("Nothing stored opens the review at the default context size")
    func opensAtTheDefaultContextSize() async {
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(.demoRepository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(.demoRepository)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(.demoRepository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.demoRepository)
            }
        }
        #expect(store.state.review?.context == .default)
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }
    }

    @Test(
        "Bringing the app forward on the chooser asks what is waiting, and re-checks nothing else",
        .tags(.reviewRequests)
    )
    func activationWithoutARepository() async {
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore = .noToken
        }
        // Three independent bare sends — `reread`'s door to the chooser, the clipboard look, the
        // once-per-process sweep — race each other with no ordering between them; only their sum
        // is worth pinning down.
        store.exhaustivity = .off

        // No review to re-read — but the chooser is on screen, and what is waiting on the reviewer
        // may have changed while the app was in the background.
        await store.send(.windowBecameKey)
        await store.receive(\.launch.reviewRequestsResponse)
        await store.receive(\.launch.ownPullRequestsResponse)

        #expect(store.state.launch.reviewRequests == .answered([]))
        #expect(store.state.launch.hasSweptFullStore)
    }

    // MARK: - Manual refresh (issue #56)

    @Test("⌘R with a review installed re-reads it and raises the toolbar's spinner", .tags(.manualRefresh))
    func refreshWithAReviewRereadsIt() async {
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(.demoRepository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(.demoRepository)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(.demoRepository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.demoRepository)
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        await store.send(.refreshRequested)
        await store.receive(\.review.refreshRequested) { $0.review?.isAskingAgain = true }
        // Nothing changed on disk, so the re-read changes no state beyond clearing the flag.
        await store.receive(\.review.changedFilesResponse.success) { $0.review?.isAskingAgain = false }
    }

    @Test("⌘R on the chooser re-fetches what is waiting and re-runs the sweep", .tags(.manualRefresh))
    func refreshWithoutAReviewAsksTheChooser() async {
        let gone = URL(filePath: "/demo/gone", directoryHint: .isDirectory)
        emptyTheChooser(with: [recorded(gone)])
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.workingTreeGrants = .scripted(resolves: false)
            $0.reviewRequests.reviewRequests = { [] }
            $0.reviewRequests.ownPullRequests = { [] }
            $0.gitHubTokenStore = .noToken
        }
        // The sweep is part of what ⌘R asks for, not only the fetch — and the full-store sweep
        // runs alongside the window's own, over the same short list here, so the row goes twice;
        // which of the two carries the removal is not this test's concern.
        store.exhaustivity = .off

        await store.send(.refreshRequested)
        await store.receive(\.launch.reviewRequestsResponse)
        await store.receive(\.launch.ownPullRequestsResponse)

        #expect(store.state.launch.recentReviews.isEmpty)
        #expect(store.state.launch.hasSweptFullStore)
    }

    // MARK: - Pull requests

    @Test("Opening a pull request puts it in the chooser beside the working trees", .tags(.recentReviews))
    func opensAPullRequest() async {
        emptyTheChooser()
        let pullRequest = DemoRepository.pullRequestURL
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.pullRequest)
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }

        await store.send(.launch(.pullRequestOpened(pullRequest))) {
            $0.$reviewsOnScreen.withLock { $0 = onScreen(pullRequest) }
            // Recorded, and still never resumed: a pull request is a review the reviewer came
            // back to, and no grant rides along because it lives on the host.
            $0.launch.$recentReviews.withLock { $0 = [.pullRequest(pullRequest, at: openedAt)] }
        }
        await store.receive(\.launch.delegate.openPullRequest) {
            $0.review = installed(DemoRepository.pullRequest.ref)
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(
                files: DemoRepository.pullRequest.changedFiles,
                threads: DemoRepository.pullRequest.reviewThreads,
                pullRequest: DemoRepository.pullRequest.facts
            ))
        }

        #expect(store.state.review?.isPullRequest == true)
        // Never "awaiting" for a recent row: it has already been on screen with its address, so
        // it names the pull request rather than holding a placeholder.
        #expect(store.state.launch.recentContents.map(\.row.label) == ["CodeReview#42"])
        #expect(store.state.launch.recentContents.map(\.row.title) == [nil])
    }

    @Test("A --pr the shell could not resolve lands on the start screen, visibly")
    func aFailedLaunchResolutionShowsWhy() async {
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.pullRequest)
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }

        // An explicit ask fails visibly where the automatic resume used to fail silently.
        await store.send(.launch(.pullRequestLaunchFailed("‘nonsense’ is not a pull request."))) {
            $0.launch.launchFailure = "‘nonsense’ is not a pull request."
        }
        #expect(store.state.review == nil)

        // The next successful open supersedes the complaint.
        await store.send(.launch(.pullRequestOpened(DemoRepository.pullRequestURL))) {
            $0.$reviewsOnScreen.withLock { $0 = onScreen(DemoRepository.pullRequestURL) }
            $0.launch.launchFailure = nil
            $0.launch.$recentReviews.withLock { $0 = [.pullRequest(DemoRepository.pullRequestURL, at: openedAt)] }
        }
        await store.receive(\.launch.delegate.openPullRequest) {
            $0.review = installed(DemoRepository.pullRequest.ref)
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(
                files: DemoRepository.pullRequest.changedFiles,
                threads: DemoRepository.pullRequest.reviewThreads,
                pullRequest: DemoRepository.pullRequest.facts
            ))
        }
    }

    // MARK: - Signing in with the GitHub CLI

    @Test("A machine with gh is offered its token, and that token opens the review", .tags(.ghTokenHandover))
    func theGitHubCLITokenOpensTheReview() async {
        // Seeded with the row this open would record, so the recording is a no-op here: what this
        // test is about is the handover, and `opensAPullRequest` is where the row is asserted.
        emptyTheChooser(with: [.pullRequest(DemoRepository.pullRequestURL, at: openedAt)])
        let saved = LockIsolated<[String]>([])
        let pullRequest = DemoRepository.pullRequestURL
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.pullRequest)
            $0.gitHubCLI.probe = { true }
            $0.gitHubCLI.token = { "gho_from_the_cli\n" }
            $0.gitHubTokenStore.read = { saved.value.last }
            $0.gitHubTokenStore.save = { token in saved.withValue { $0.append(token) } }
            $0.date = .constant(openedAt)
        }

        await store.send(.launch(.pullRequestOpened(pullRequest))) {
            $0.launch.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.launch.tokenPrompt.appeared)
        await store.receive(\.launch.tokenPrompt.gitHubCLIAvailable) {
            $0.launch.tokenPrompt?.canUseGitHubCLI = true
        }

        // Through the field a pasted token lands in, and out through the door that one leaves by.
        await store.send(.launch(.tokenPrompt(.gitHubCLITokenRequested)))
        await store.receive(\.launch.tokenPrompt.tokenChanged) {
            // The review the saved token opens settles with this hop: shared state is held
            // against the first assertion the chain reaches (issue #101).
            $0.$reviewsOnScreen.withLock { $0 = onScreen(pullRequest) }
            $0.launch.tokenPrompt?.token = "gho_from_the_cli\n"
        }
        await store.receive(\.launch.tokenPrompt.saveTapped)
        await store.receive(\.launch.tokenPrompt.delegate.saved) { $0.launch.tokenPrompt = nil }
        await store.receive(\.launch.pullRequestOpened)
        await store.receive(\.launch.delegate.openPullRequest) {
            $0.review = installed(DemoRepository.pullRequest.ref)
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(
                files: DemoRepository.pullRequest.changedFiles,
                threads: DemoRepository.pullRequest.reviewThreads,
                pullRequest: DemoRepository.pullRequest.facts
            ))
        }

        // Copied into the Keychain rather than referenced, and trimmed like any pasted one: a
        // later `gh auth logout` reads here as a revoked token would (ADR-012).
        #expect(saved.value == ["gho_from_the_cli"])
    }

    @Test("A review whose credential is refused reaches the door, which asks again", .tags(.tokenReplacement))
    func aRefusedCredentialReachesTheDoor() async {
        let error = ReviewError.unauthorized(host: "github.com")
        let pullRequest = DemoRepository.pullRequestURL
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State(review: installed(DemoRepository.pullRequest.ref))) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
            $0.gitHubCLI.probe = { false }
        }

        await store.send(.review(.onTask)) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.failure) {
            $0.review?.isLoading = false
            $0.review?.loadFailure = error.localizedDescription
            $0.review?.hasReportedRefusedCredential = true
        }
        await store.receive(\.review.delegate.credentialRefused)
        await store.receive(\.launch.tokenRefused) {
            $0.launch.tokenPrompt = TokenPromptFeature.State(pullRequest: pullRequest)
        }
        await store.receive(\.launch.tokenPrompt.appeared)
        await store.receive(\.launch.tokenPrompt.gitHubCLIAvailable)

        // The review stays behind the prompt with its reason on screen: cancelling must not leave
        // the reviewer wondering what failed.
        #expect(store.state.review?.loadFailure == error.localizedDescription)
    }

    // MARK: - The grant (issue #48)

    @Test("The grant goes with the review it belongs to", .tags(.repositoryGrant))
    func replacingAReviewGivesItsGrantBack() async {
        let first = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let second = URL(filePath: "/demo/second", directoryHint: .isDirectory)
        let releasedGrants = LockIsolated<[URL]>([])
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted(released: { url in releasedGrants.withValue { $0.append(url) } })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(first)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(first)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(first) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(first)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }
        // Nothing given back yet: the review that holds the grant is still open.
        releasedGrants.withValue { #expect($0.isEmpty) }

        await store.send(.launch(.repositoryOpened(second)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(second), recorded(first)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(second) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(second)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        releasedGrants.withValue { #expect($0 == [first]) }
    }

    // MARK: - Leaving a review (issue #120)

    @Test("Leaving a review gives its grant back and puts the chooser up", .tags(.leaveReview))
    func leavingAReviewReleasesItsGrantAndTheOnScreenHold() async {
        let repository = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let releasedGrants = LockIsolated<[URL]>([])
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted(released: { url in releasedGrants.withValue { $0.append(url) } })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(repository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(repository)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(repository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(repository)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        await store.send(.review(.delegate(.leftForChooser))) {
            $0.review = nil
            $0.$reviewsOnScreen.withLock { $0 = ReviewsOnScreen() }
        }
        releasedGrants.withValue { #expect($0 == [repository]) }
    }

    @Test("Leaving a pull request drops the on-screen hold and releases no grant", .tags(.leaveReview))
    func leavingAPullRequestReleasesNoGrant() async {
        emptyTheChooser()
        let releasedGrants = LockIsolated<[URL]>([])
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.pullRequest)
            $0.workingTreeGrants = .scripted(released: { url in releasedGrants.withValue { $0.append(url) } })
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }

        await store.send(.launch(.pullRequestOpened(DemoRepository.pullRequestURL))) {
            $0.$reviewsOnScreen.withLock { $0 = onScreen(DemoRepository.pullRequestURL) }
            $0.launch.$recentReviews.withLock { $0 = [.pullRequest(DemoRepository.pullRequestURL, at: openedAt)] }
        }
        await store.receive(\.launch.delegate.openPullRequest) {
            $0.review = installed(DemoRepository.pullRequest.ref)
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(
                files: DemoRepository.pullRequest.changedFiles,
                threads: DemoRepository.pullRequest.reviewThreads,
                pullRequest: DemoRepository.pullRequest.facts
            ))
        }

        await store.send(.review(.delegate(.leftForChooser))) {
            $0.review = nil
            $0.$reviewsOnScreen.withLock { $0 = ReviewsOnScreen() }
        }
        releasedGrants.withValue { #expect($0.isEmpty) }
    }

    /// `.searchable`'s own teardown writes its text binding back to `""` one render after `review`
    /// goes `nil` — late enough that the scoped child store the view still holds is one `ifLet`
    /// has already let go of. The query has to be empty *before* that render, or the write lands
    /// as a live send into a store TCA no longer owns (issue #183).
    @Test("Leaving a review with a kept query clears it first, ahead of .searchable's own teardown write",
          .tags(.fileSearch))
    func leavingWithAKeptQueryClearsItFirst() async {
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State(review: .loaded(.mixedChanges, focus: .fileList))) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
        }

        // `/`, type, `↩` — the plan's own "keeps the query" path: `isSearching` ends but the query
        // survives.
        await store.send(.review(.keyPressed(KeyInput(.slash)))) {
            $0.review?.fileTree.startSearch()
        }
        await store.send(.review(.fileTree(.searchQueryChanged("Rea")))) {
            $0.review?.fileTree.setSearchQuery("Rea")
        }
        await store.send(.review(.keyPressed(KeyInput(.return)))) {
            $0.review?.fileTree.endSearch(clearing: false)
        }
        #expect(store.state.review?.fileTree.searchQuery == "Rea")

        // `Esc` from the file list leaves the review — and clears the query in the same step,
        // before the parent ever nils `review`.
        await store.send(.review(.keyPressed(KeyInput(.escape)))) {
            $0.review?.fileTree.endSearch(clearing: true)
        }
        await store.receive(\.review.delegate.leftForChooser) {
            $0.review = nil
            $0.$reviewsOnScreen.withLock { $0 = ReviewsOnScreen() }
        }
    }

    @Test(
        "Reopening the repository already under review holds the new grant before releasing the old one",
        .tags(.repositoryGrant)
    )
    func reopeningHoldsTheNewGrantBeforeReleasingTheOld() async {
        let repository = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        // One log for both halves of the grant, so the test can see their relative order rather
        // than just that each happened — `LaunchFeature` holds, `AppFeature` releases, and the
        // hold must land first or the repository already under review goes grantless mid-swap
        // under the sandbox.
        let order = LockIsolated<[String]>([])
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted(
                held: { _ in order.withValue { $0.append("hold") } },
                released: { _ in order.withValue { $0.append("release") } }
            )
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(repository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(repository)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(repository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(repository)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }
        order.withValue { #expect($0 == ["hold"]) }

        // The same repository, opened again while it is already under review — the row already
        // carries this bookmark, so recording it again leaves the chooser unchanged.
        await store.send(.launch(.repositoryOpened(repository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(repository)] }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(repository)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        order.withValue { #expect($0 == ["hold", "hold", "release"]) }
    }

    @Test("A pull request opened over a working tree gives the working tree's grant back", .tags(.repositoryGrant))
    func aPullRequestReleasesTheWorkingTreesGrant() async {
        let repository = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let releasedGrants = LockIsolated<[URL]>([])
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted(released: { url in releasedGrants.withValue { $0.append(url) } })
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(repository)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(repository)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(repository) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(repository)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        await store.send(.launch(.pullRequestOpened(DemoRepository.pullRequestURL))) {
            $0.$reviewsOnScreen.withLock { $0 = onScreen(DemoRepository.pullRequestURL) }
            $0.launch.$recentReviews.withLock {
                $0 = [.pullRequest(DemoRepository.pullRequestURL, at: openedAt), recorded(repository)]
            }
        }
        await store.receive(\.launch.delegate.openPullRequest) {
            $0.review = installed(DemoRepository.pullRequest.ref)
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        releasedGrants.withValue { #expect($0 == [repository]) }
        // The working tree's row stays: opening a pull request over it replaces the review, not the
        // chooser's memory of everything before it.
        #expect(store.state.launch.recentReviews.count == 2)
    }

    // MARK: - A worktree's second grant (issue #48)

    @Test(
        "An ordinary repository opened over a worktree gives both grants back and inherits neither",
        .tags(.linkedWorktree)
    )
    func openingOverAWorktreeGivesBothGrantsBack() async {
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        let plain = URL(filePath: "/demo/other", directoryHint: .isDirectory)
        let releasedGrants = LockIsolated<[URL]>([])
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted(
                walk: { $0 == worktree ? .needsMainRepository(at: main) : nil },
                released: { url in releasedGrants.withValue { $0.append(url) } }
            )
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(worktree)))
        await store.receive(\.launch.repositoryGrantResponse) {
            $0.launch.rootPrompt = LaunchFeature.RepositoryRootPrompt(chosen: worktree, needed: .theMainRepository(main))
        }
        await store.send(.launch(.repositoryRootConfirmed)) {
            $0.launch.rootPrompt = nil
            $0.launch.rootPanel = LaunchFeature.RepositoryRootPrompt(chosen: worktree, needed: .theMainRepository(main))
        }
        await store.send(.launch(.repositoryRootGranted(main))) {
            $0.launch.rootPanel = nil
        }
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(worktree, supporting: main)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(worktree) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(worktree)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        await store.send(.launch(.repositoryOpened(plain)))
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(plain), recorded(worktree, supporting: main)] }
                // Its own row, carrying no second grant: an ordinary repository opened over a worktree
                // must not inherit the worktree's, or opening it again would hold a folder that has
                // nothing to do with it — `release` alone gives both of the old review's grants back
                // (ADR-011), with nothing above the seam left to carry a stray one forward.
                state.$reviewsOnScreen.withLock { $0 = onScreen(plain) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(plain)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        releasedGrants.withValue { #expect($0 == [worktree, main]) }
    }

    @Test("A pull request opened over a worktree gives both of its grants back", .tags(.linkedWorktree))
    func aPullRequestReleasesBothOfAWorktreesGrants() async {
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        let releasedGrants = LockIsolated<[URL]>([])
        emptyTheChooser()
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted(
                walk: { $0 == worktree ? .needsMainRepository(at: main) : nil },
                released: { url in releasedGrants.withValue { $0.append(url) } }
            )
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.repositoryOpened(worktree)))
        await store.receive(\.launch.repositoryGrantResponse) {
            $0.launch.rootPrompt = LaunchFeature.RepositoryRootPrompt(chosen: worktree, needed: .theMainRepository(main))
        }
        await store.send(.launch(.repositoryRootConfirmed)) {
            $0.launch.rootPrompt = nil
            $0.launch.rootPanel = LaunchFeature.RepositoryRootPrompt(chosen: worktree, needed: .theMainRepository(main))
        }
        await store.send(.launch(.repositoryRootGranted(main))) {
            $0.launch.rootPanel = nil
        }
        await store.receive(\.launch.repositoryGrantResponse) { state in
            matchingGrants(dependencies) {
                state.launch.$recentReviews.withLock { $0 = [recorded(worktree, supporting: main)] }
                state.$reviewsOnScreen.withLock { $0 = onScreen(worktree) }
            }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(worktree)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        await store.send(.launch(.pullRequestOpened(DemoRepository.pullRequestURL))) {
            $0.$reviewsOnScreen.withLock { $0 = onScreen(DemoRepository.pullRequestURL) }
            $0.launch.$recentReviews.withLock {
                $0 = [
                    .pullRequest(DemoRepository.pullRequestURL, at: openedAt),
                    recorded(worktree, supporting: main)
                ]
            }
        }
        await store.receive(\.launch.delegate.openPullRequest) {
            $0.review = installed(DemoRepository.pullRequest.ref)
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        await store.receive(\.review.changedFilesResponse.success) {
            $0.review?.isLoading = false
            $0.review?.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        }

        releasedGrants.withValue { #expect($0 == [worktree, main]) }
        // The worktree's row keeps both of its grants: what was replaced is the review, not the
        // chooser's memory of how to open that worktree again.
        #expect(store.state.launch.recentReviews.last == recorded(worktree, supporting: main))
    }

    @Test(
        "A worktree row whose repository cannot be read keeps the review and both grants",
        .tags(.linkedWorktree)
    )
    func aWorktreeRowThatCannotBeReadKeepsBothGrants() async {
        let worktree = URL(filePath: "/demo/CodeReview-side", directoryHint: .isDirectory)
        let main = URL(filePath: "/demo/CodeReview", directoryHint: .isDirectory)
        let error = ReviewError.notARepository(path: "/gone")
        let releasedGrants = LockIsolated<[URL]>([])
        let row = recorded(worktree, supporting: main)
        emptyTheChooser(with: [row])

        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
            $0.workingTreeGrants = .scripted(released: { url in releasedGrants.withValue { $0.append(url) } })
            $0.date = .constant(openedAt)
        }
        let dependencies = store.dependencies

        await store.send(.launch(.recentReviewOpened(row.id))) {
            $0.$reviewsOnScreen.withLock { $0 = onScreen(worktree) }
        }
        await store.receive(\.launch.delegate.openWorkingTree) { state in
            matchingGrants(dependencies) {
                state.review = installed(.workingTree(WorkingTreeGrants.grantForTesting(worktree)))
            }
        }
        await store.receive(\.review.onTask) { $0.review?.isLoading = true }
        // The review stays and says why, and neither grant is given back — the reviewer is still in
        // this repository, and a reload is one keypress away.
        await store.receive(\.review.changedFilesResponse.failure) {
            $0.review?.isLoading = false
            $0.review?.loadFailure = error.localizedDescription
        }
        releasedGrants.withValue { #expect($0.isEmpty) }
        #expect(store.state.launch.recentReviews == [row])
    }

    // MARK: - The clipboard offer (issue #101)

    @Test("Coming forward looks at the clipboard, and ⌘R deliberately never does",
          .tags(.clipboardSuggestion))
    func onlyActivationLooksAtTheClipboard() async {
        emptyTheChooser()
        let looks = LockIsolated(0)
        let store = TestStore(initialState: AppFeature.State(review: .loaded(.mixedChanges))) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .quiet
            $0.pasteboard.changeCount = {
                looks.withValue { $0 += 1 }
                return 0
            }
        }
        store.exhaustivity = .off

        await store.send(.windowBecameKey)
        await store.skipReceivedActions()
        #expect(looks.value == 1)

        // ⌘R means *ask this surface again*, not *offer me something else* (issue #56).
        await store.send(.refreshRequested)
        await store.skipReceivedActions()
        #expect(looks.value == 1)
    }

    @Test("Nothing is offered while an edit is half-typed", .tags(.clipboardSuggestion))
    func aHalfTypedEditKeepsTheOfferAway() async {
        emptyTheChooser()
        let looks = LockIsolated(0)
        let store = TestStore(initialState: AppFeature.State(review: .loaded(.mixedChanges, focus: .diff))) {
            AppFeature()
        } withDependencies: {
            var reviewAdapter = ReviewAdapter.quiet
            // `i` reads the whole file through the seam before a session can open (ADR-010).
            reviewAdapter.read = { _, path in
                guard let content = DemoRepository.mixedChanges.content(for: path) else {
                    throw ReviewError.editRefused(path: path, reason: "no fixture text for \(path)")
                }
                return content
            }
            $0.reviewAdapter = reviewAdapter
            $0.pasteboard.changeCount = {
                looks.withValue { $0 += 1 }
                return 0
            }
        }
        store.exhaustivity = .off
        await store.send(.review(.keyPressed(KeyInput(.i))))
        await store.skipReceivedActions()
        #expect(store.state.review?.hasHandedOverKeyboard == true)

        await store.send(.windowBecameKey)
        await store.skipReceivedActions()

        // The pasteboard is not even asked for its count. The next activation asks again.
        #expect(looks.value == 0)
    }

    @Test("Installing a review moves the on-screen count off the one it replaces",
          .tags(.clipboardSuggestion))
    func installingMovesTheOnScreenCount() async {
        emptyTheChooser()
        let first = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let second = URL(filePath: "/demo/second", directoryHint: .isDirectory)
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .quiet
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        store.exhaustivity = .off

        await store.send(.launch(.repositoryOpened(first)))
        await store.skipReceivedActions()
        #expect(store.state.reviewsOnScreen.holds(.workingTree(WorkingTreeGrants.grantForTesting(first))))

        await store.send(.launch(.repositoryOpened(second)))
        await store.skipReceivedActions()

        #expect(store.state.reviewsOnScreen.holds(.workingTree(WorkingTreeGrants.grantForTesting(second))))
        #expect(store.state.reviewsOnScreen.holds(.workingTree(WorkingTreeGrants.grantForTesting(first))) == false)
    }

    @Test("A window that closes takes its review off the count", .tags(.clipboardSuggestion))
    func closingAWindowReleasesItsReview() async {
        emptyTheChooser()
        let repository = URL(filePath: "/demo/first", directoryHint: .isDirectory)
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .quiet
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
        }
        store.exhaustivity = .off
        await store.send(.launch(.repositoryOpened(repository)))
        await store.skipReceivedActions()

        await store.send(.windowClosed)

        #expect(store.state.reviewsOnScreen.holds(.workingTree(WorkingTreeGrants.grantForTesting(repository))) == false)
    }

    // MARK: - Claude Code's tool calls

    /// A server stream that stays open until the window stops listening, and the record of what each
    /// subscription asked for and whether it has ended.
    private func listening() -> (bridge: MCPBridge, showing: LockIsolated<[ReviewRef?]>, ended: LockIsolated<Int>) {
        let showing = LockIsolated<[ReviewRef?]>([])
        let ended = LockIsolated(0)
        let bridge = MCPBridge(requests: { review in
            showing.withValue { $0.append(review) }
            return AsyncStream { continuation in
                continuation.onTermination = { _ in ended.withValue { $0 += 1 } }
            }
        })
        return (bridge, showing, ended)
    }

    @Test("A window listens for the chooser, then for the review it opens, then for the chooser again", .tags(.mcpTools))
    func theWindowListensForWhatItShows() async {
        emptyTheChooser()
        let (bridge, showing, ended) = listening()
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.mcpBridge = bridge
            $0.reviewAdapter = .demo(.pullRequest)
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }
        store.exhaustivity = .off

        await store.send(.task)
        await Task.megaYield()
        #expect(showing.value == [nil])

        await store.send(.launch(.pullRequestOpened(DemoRepository.pullRequestURL)))
        await store.skipReceivedActions()
        await Task.megaYield()
        #expect(showing.value == [nil, DemoRepository.pullRequest.ref])
        #expect(ended.value == 1)

        await store.send(.review(.delegate(.leftForChooser)))
        await Task.megaYield()
        #expect(showing.value == [nil, DemoRepository.pullRequest.ref, nil])
        #expect(ended.value == 2)

        // Closing the window ends the subscription, so a scene that lingers cannot answer.
        await store.send(.windowClosed)
        await Task.megaYield()
        #expect(ended.value == 3)
    }

    @Test("A call for the review the window shows reaches that review, and the answer goes back", .tags(.mcpTools))
    func aCallReachesTheReview() async throws {
        let (requests, continuation) = AsyncStream.makeStream(of: MCPRequest.self)
        let answers = LockIsolated<[MCPAnswer]>([])
        var review = ReviewFeature.State(review: .demoPullRequest)
        review.apply(ChangeSet(files: [], pullRequest: PullRequestFacts(
            title: "Add the server",
            body: "",
            author: "octocat",
            baseBranch: "develop",
            headBranch: "feature",
            state: .open,
            headCommit: "abc123"
        )))
        let store = TestStore(initialState: AppFeature.State(review: review)) {
            AppFeature()
        } withDependencies: {
            $0.mcpBridge = MCPBridge(requests: { _ in requests })
        }
        store.exhaustivity = .off

        await store.send(.task)
        continuation.yield(MCPRequest(review: .demoPullRequest, call: .describe) { answer in
            answers.withValue { $0.append(answer) }
        })
        await store.receive(\.mcpRequested)
        await store.receive(\.review.mcpRequested)
        await Task.megaYield()

        #expect(answers.value == [.described(MCPReviewSummary(review: .demoPullRequest, title: "Add the server", head: "abc123"))])
        await store.send(.windowClosed)
    }

    @Test("A window on the chooser takes the pull request Claude Code opens, through the door ⇧⌘O uses", .tags(.mcpTools))
    func theChooserTakesAnAddress() async throws {
        emptyTheChooser()
        let answers = LockIsolated<[MCPAnswer]>([])
        let pullRequest = DemoRepository.pullRequestURL
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.pullRequest)
            $0.gitHubTokenStore.read = { "ghp_already_there" }
            $0.date = .constant(openedAt)
        }
        store.exhaustivity = .off

        await store.send(.mcpRequested(MCPRequest(review: DemoRepository.pullRequest.ref, call: .open) { answer in
            answers.withValue { $0.append(answer) }
        }))
        await store.skipReceivedActions()
        await Task.megaYield()

        #expect(answers.value == [.accepted])
        #expect(store.state.review?.review == DemoRepository.pullRequest.ref)
        #expect(store.state.launch.recentReviews.map(\.id) == [pullRequest.absoluteString])
    }

    @Test("A window that holds a review is not taken over by Claude Code's address", .tags(.mcpTools))
    func aReviewWindowRefusesAnAddress() async throws {
        let answers = LockIsolated<[MCPAnswer]>([])
        let elsewhere = ReviewRef.pullRequest(try #require(PullRequestLocator(owner: "octo", repository: "other", number: 1)))
        let store = TestStore(initialState: AppFeature.State(review: ReviewFeature.State(review: .demoPullRequest))) {
            AppFeature()
        }
        store.exhaustivity = .off

        await store.send(.mcpRequested(MCPRequest(review: elsewhere, call: .open) { answer in
            answers.withValue { $0.append(answer) }
        }))
        await Task.megaYield()

        #expect(answers.value == [.refused("That window already shows a review.")])
        #expect(store.state.review?.review == .demoPullRequest)
    }

    @Test("A request for a new window is counted for the shell to act on, and answered", .tags(.mcpTools))
    func aNewWindowIsAskedFor() async throws {
        let answers = LockIsolated<[MCPAnswer]>([])
        let store = TestStore(initialState: AppFeature.State(review: ReviewFeature.State(review: .demoPullRequest))) {
            AppFeature()
        }

        await store.send(.mcpRequested(MCPRequest(review: .demoPullRequest, call: .openWindow) { answer in
            answers.withValue { $0.append(answer) }
        })) {
            $0.newWindowRequests = 1
        }
        await Task.megaYield()

        #expect(answers.value == [.accepted])
    }

    @Test("A call for a review this window no longer shows is refused instead of applied to another", .tags(.mcpTools))
    func aCallForAnotherReviewIsRefused() async throws {
        let (requests, continuation) = AsyncStream.makeStream(of: MCPRequest.self)
        let answers = LockIsolated<[MCPAnswer]>([])
        let elsewhere = ReviewRef.pullRequest(try #require(PullRequestLocator(owner: "octo", repository: "other", number: 1)))
        let store = TestStore(initialState: AppFeature.State(review: ReviewFeature.State(review: .demoPullRequest))) {
            AppFeature()
        } withDependencies: {
            $0.mcpBridge = MCPBridge(requests: { _ in requests })
        }
        store.exhaustivity = .off

        await store.send(.task)
        continuation.yield(MCPRequest(review: elsewhere, call: .describe) { answer in
            answers.withValue { $0.append(answer) }
        })
        await store.receive(\.mcpRequested)
        await Task.megaYield()

        #expect(answers.value == [.refused("That window no longer shows the review.")])
        await store.send(.windowClosed)
    }
}

/// The one argument the app takes, read before anything is on screen (see *Launch arguments*).
@Suite("Pull request launch")
struct PullRequestLaunchTests {
    @Test("--pr opens the pull request the argument names")
    func aPullRequestURLIsOpened() {
        #expect(
            PullRequestLaunch.url(fromArguments: ["CodeReview", "--pr", "https://github.com/o/r/pull/7"])
                == URL(string: "https://github.com/o/r/pull/7")
        )
    }

    @Test(
        "Anything else is a launch that resumes instead",
        arguments: [
            ["CodeReview"],
            ["CodeReview", "--pr"],
            // A bare number needs the cwd's `origin` to resolve, which is a git question and
            // therefore below the seam: the composition root hands it to `PullRequestResolver`,
            // so it is not a URL this parser can answer with.
            ["CodeReview", "--pr", "40"],
            ["CodeReview", "--pr", "https://gitlab.com/o/r/pull/7"],
            ["CodeReview", "--pr", "https://github.com/o/r/issues/7"],
            ["CodeReview", "https://github.com/o/r/pull/7"]
        ]
    )
    func anythingElseOpensNothing(arguments: [String]) {
        #expect(PullRequestLaunch.url(fromArguments: arguments) == nil)
    }

    // MARK: - What the window is called

    @Test("A pull request names its window after itself, with its address below", .tags(.pullRequestInfo))
    func theWindowTakesThePullRequestsTitle() {
        var state = AppFeature.State(review: .loaded(.pullRequest))

        #expect(state.windowTitle == "Read the GitHub seam through one transport")
        #expect(state.windowSubtitle == "JulianKahnert/CodeReview #42")
        #expect(state.pullRequestBadge == .open)

        // Before the first read there is no title to take, so the address stands where it always
        // did and the line below it stays empty.
        state = AppFeature.State(review: installed(DemoRepository.pullRequest.ref))
        #expect(state.windowTitle == "JulianKahnert/CodeReview #42")
        #expect(state.windowSubtitle.isEmpty)
        // The badge comes with the facts: a button that would refuse the press is not offered.
        #expect(state.pullRequestBadge == nil)
    }

    @Test("A working tree is still named after its folder, and offers no badge", .tags(.pullRequestInfo))
    func aWorkingTreeKeepsItsFolderName() {
        let state = AppFeature.State(review: .loaded(.mixedChanges))

        #expect(state.windowTitle == "mixedChanges")
        #expect(state.windowSubtitle.isEmpty)
        #expect(state.pullRequestBadge == nil)
        // And the chooser is the app, which no review names.
        #expect(AppFeature.State().windowTitle == "CodeReview")
        #expect(AppFeature.State().pullRequestBadge == nil)
    }

    @Test("--directory says where a number or a bare --pr is to be resolved")
    func theDirectoryIsRead() {
        // What a launcher has to pass, because `open` gives the app it launches a working
        // directory of `/` — a fact about `open` that outlived the terminal command (ADR-011).
        let directory = PullRequestLaunch.directory(
            fromArguments: ["CodeReview", "--directory", "/Users/octo/review", "--pr", "43"]
        )

        #expect(directory?.path(percentEncoded: false) == "/Users/octo/review/")
    }

    @Test(
        "Without a usable --directory the app stays where it was launched",
        arguments: [
            ["CodeReview", "--pr", "43"],
            ["CodeReview", "--directory"],
            // The next token is another flag, so it is not this one's value.
            ["CodeReview", "--directory", "--pr", "43"],
            ["CodeReview", "--directory", ""]
        ]
    )
    func noDirectoryIsRead(arguments: [String]) {
        #expect(PullRequestLaunch.directory(fromArguments: arguments) == nil)
    }
}

// MARK: - Fixtures

/// The label `AppFeature.install` gives a freshly opened review — a working tree's folder name,
/// a pull request's own label (AppFeature.swift:110-121) — so a `store.receive` assertion names
/// the state the same way the reducer does. Read back through the grant store rather than the
/// `URL` a call site already has to hand, so a resumed row (whose label is its own, not the
/// reducer's fresh `resolvingSymlinksInPath()`) still names what the reducer actually installed.
private func installed(_ review: ReviewRef, context: DiffContext = .default) -> ReviewFeature.State {
    let displayName: String
    let xcodeProject: URL?
    switch review {
    case let .pullRequest(locator):
        displayName = locator.label
        xcodeProject = nil

    case let .workingTree(grant):
        xcodeProject = WorkingTreeGrants.liveValue.label(grant).map { URL(filePath: $0) }
        displayName = xcodeProject?.lastPathComponent ?? ""
    }
    return ReviewFeature.State(
        review: review,
        displayName: displayName,
        xcodeProject: xcodeProject,
        context: context
    )
}
