import ComposableArchitecture
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// Which step's anchor is actually on screen, and which move retires it — `guidedTour` is
/// scripted throughout, the shape every `@DependencyClient` test in this suite takes, so an
/// unscripted reach fails loudly rather than silently touching TipKit's real datastore.
/// `.dependencies` for `AppFeatureTests`' reason: the installs below record through
/// `@Shared(.recentReviews)`, which is one in-memory store for the whole process under test.
@Suite("Guided tour", .dependencies { $0.mcpBridge = .previewValue })
@MainActor
struct GuidedTourTests {
    /// Written false before every test: `reviewing(_:)`'s own override does not survive an
    /// exhaustive `TestStore` comparison reliably under `.dependencies`, but a write here, ahead
    /// of the test body, does — `MarkAdvanceTests` is the suite that tests the switch itself.
    init() {
        resetMovesOnAfterMarking()
    }

    // MARK: - Which anchor is live

    @Test("openRepository is live on the chooser, and under none of its cards", .tags(.guidedTour))
    func openRepositoryNarrowsToAnUncoveredChooser() {
        var chooser = LaunchFeature.State()
        chooser.tourStep = .openRepository
        #expect(chooser.openRepositoryTourStep == .openRepository)

        chooser.openPrompt = LaunchFeature.OpenPullRequestPrompt()
        #expect(chooser.hasCardUp)
        #expect(chooser.openRepositoryTourStep == nil)
    }

    @Test("Once the tour has walked on, the chooser anchors nothing", .tags(.guidedTour))
    func theChooserHoldsOnlyItsOwnStep() {
        var chooser = LaunchFeature.State()
        chooser.tourStep = .welcome
        #expect(chooser.openRepositoryTourStep == nil)
    }

    @Test("The group's cursor reaches the chooser", .tags(.guidedTour))
    func theChooserLearnsTheStep() async {
        let store = TestStore(initialState: LaunchFeature.State()) {
            LaunchFeature()
        }

        await store.send(.tourStepChanged(.openRepository)) { $0.tourStep = .openRepository }
        await store.send(.tourStepChanged(nil)) { $0.tourStep = nil }
    }

    @Test("The welcome card is live in every mode", .tags(.guidedTour))
    func welcomeIsAlwaysVisible() {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        state.tourStep = .welcome
        #expect(state.tourAnchor == .welcome)

        state.setFocus(.diff)
        #expect(state.tourAnchor == .welcome)
    }

    @Test("fileMode is live only on the file list", .tags(.guidedTour))
    func fileModeNarrowsToTheFileList() {
        var onFileList = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        onFileList.tourStep = .fileMode
        onFileList.syncTourAnchor()
        #expect(onFileList.tourAnchor == .fileMode)

        var onDiff = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        onDiff.tourStep = .fileMode
        onDiff.syncTourAnchor()
        #expect(onDiff.tourAnchor == nil)
    }

    @Test("hunkMode and lineMode are both anchored on the diff", .tags(.guidedTour))
    func hunkAndLineModeAnchorOnTheDiff() {
        var hunk = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        hunk.tourStep = .hunkMode
        hunk.syncTourAnchor()
        #expect(hunk.tourAnchor == .hunkMode)

        var line = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        line.tourStep = .lineMode
        line.syncTourAnchor()
        #expect(line.tourAnchor == .lineMode)

        // Neither is anchored back on the file list.
        var onFileList = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        onFileList.tourStep = .hunkMode
        onFileList.syncTourAnchor()
        #expect(onFileList.tourAnchor == nil)
    }

    @Test("pullRequestInfo is suppressed on a working tree, live on a pull request", .tags(.guidedTour))
    func pullRequestInfoNeedsAPullRequest() {
        var workingTree = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        workingTree.tourStep = .pullRequestInfo
        #expect(workingTree.isPullRequest == false)
        #expect(workingTree.tourAnchor == nil)

        var pullRequest = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        pullRequest.tourStep = .pullRequestInfo
        #expect(pullRequest.isPullRequest)
        #expect(pullRequest.tourAnchor == .pullRequestInfo)
    }

    // MARK: - What the welcome card claims

    @Test("Every key the welcome card names is a bound key", .tags(.guidedTour))
    func theWelcomeCardNamesOnlyBoundKeys() {
        for move in WelcomeTip.moves {
            for input in move.inputs {
                #expect(ReviewFeature.keymap[input] != nil, "\(input.cap) is on the card but bound to nothing")
            }
        }
    }

    @Test("The card's keys read as the rest of the app writes them", .tags(.guidedTour))
    func theWelcomeCardUsesTheAppsOwnCaps() {
        let caps = WelcomeTip.moves.flatMap { $0.inputs.map(\.cap) }
        #expect(caps == ["h", "j", "k", "l", "space", "o", "?"])
    }

    @Test("Every key a tip names is a bound key, written as the app writes it", .tags(.guidedTour))
    func theTipsNameOnlyBoundKeys() {
        let named = [FileModeTip.source, HunkModeTip.source, LineModeTip.source].flatMap(TipProse.caps)
        let bound = Set(ReviewFeature.keymap.keys.map(\.cap))
        #expect(named.isEmpty == false)
        for cap in named {
            #expect(bound.contains(cap), "\(cap) is named in a tip but bound to nothing")
        }
    }

    @Test("A tip's prose keeps everything outside the brackets", .tags(.guidedTour))
    func markingAKeyLeavesTheSentenceIntact() {
        let plain = String(LineModeTip.source.filter { $0 != "[" && $0 != "]" })
        #expect(String(TipProse.marked(LineModeTip.source).characters) == plain)
    }

    // MARK: - What retires a step

    @Test("Opening any review retires the chooser's step", .tags(.guidedTour))
    func installingAReviewRetiresOpenRepository() async {
        let retired = LockIsolated<[TourStep]>([])
        var state = AppFeature.State()
        state.launch.tourStep = .openRepository
        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }
        store.exhaustivity = .off

        await store.send(.launch(.repositoryOpened(.demoRepository)))
        await store.skipReceivedActions(strict: false)
        await store.finish()

        #expect(store.state.review != nil)
        #expect(retired.value == [.openRepository])
    }

    @Test("Opening a review before the tour's first step retires nothing", .tags(.guidedTour))
    func installingAReviewOutOfOrderRetiresNothing() async {
        let retired = LockIsolated<[TourStep]>([])
        var state = AppFeature.State()
        // The chooser's step has already gone; the welcome card is what is waiting.
        state.launch.tourStep = .welcome
        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
            $0.workingTreeGrants = .scripted()
            $0.date = .constant(openedAt)
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }
        store.exhaustivity = .off

        await store.send(.launch(.repositoryOpened(.demoRepository)))
        await store.skipReceivedActions(strict: false)
        await store.finish()

        #expect(store.state.review != nil)
        #expect(retired.value.isEmpty)
    }

    @Test("Descending from the file list retires fileMode, once", .tags(.guidedTour))
    func descendingRetiresFileModeOnce() async {
        let retired = LockIsolated<[TourStep]>([])
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        // Only the live step retires (issue #155's review round): the fixture has to say so, or
        // descending would rightly leave `retired` empty.
        state.tourStep = .fileMode
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }

        await store.press(.l) { $0.setFocus(.diff) }
        await store.finish()
        #expect(retired.value == [.fileMode])

        // Walking hunks afterwards is not a second transition into `.diff`.
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        #expect(retired.value == [.fileMode])
    }

    @Test("Descending before the tour reaches file-mode retires nothing", .tags(.guidedTour))
    func descendingOutOfOrderRetiresNothing() async {
        let retired = LockIsolated<[TourStep]>([])
        // `tourStep` defaults to `nil` — the tour has not even shown the welcome card yet.
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .fileList)) {
            ReviewFeature()
        } withDependencies: {
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }

        await store.press(.l) { $0.setFocus(.diff) }
        await store.finish()

        #expect(retired.value.isEmpty, "descending before its turn must not drop the file-mode step")
    }

    @Test("Marking the highlighted hunk retires hunkMode", .tags(.guidedTour))
    func markingRetiresHunkMode() async {
        let retired = LockIsolated<[TourStep]>([])
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        state.tourStep = .hunkMode
        let store = TestStore.marking(state)
        store.dependencies.guidedTour.retire = { step in retired.withValue { $0.append(step) } }

        await store.pressSpace()

        #expect(retired.value == [.hunkMode])
    }

    @Test("A mark outside the diff pane does not retire hunkMode", .tags(.guidedTour))
    func markingElsewhereDoesNotRetireHunkMode() async {
        let retired = LockIsolated<[TourStep]>([])
        let store = TestStore.marking(.loaded(.mixedChanges, focus: .fileList))
        store.dependencies.guidedTour.retire = { step in retired.withValue { $0.append(step) } }

        await store.pressSpace()

        #expect(retired.value.isEmpty)
    }

    @Test("Marking in hunk-mode before the tour reaches it retires nothing", .tags(.guidedTour))
    func markingOutOfOrderRetiresNothing() async {
        let retired = LockIsolated<[TourStep]>([])
        // `tourStep` defaults to `nil` — file-mode has not even retired yet.
        let store = TestStore.marking(.loaded(.mixedChanges, focus: .diff))
        store.dependencies.guidedTour.retire = { step in retired.withValue { $0.append(step) } }

        await store.pressSpace()

        #expect(retired.value.isEmpty, "marking before hunk-mode's turn must not drop the step")
    }

    @Test("Entering line-mode retires hunkMode and lineMode, each once", .tags(.guidedTour))
    func enteringLineModeRetiresBoth() async {
        let retired = LockIsolated<[TourStep]>([])
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .diff)) {
            ReviewFeature()
        } withDependencies: {
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }
        store.exhaustivity = .off

        await store.press(.l)
        await store.settle()

        #expect(store.state.focus == .lines)
        #expect(retired.value == [.hunkMode, .lineMode])
    }

    @Test("Opening the pull request's info card retires pullRequestInfo", .tags(.guidedTour))
    func openingInfoCardRetiresPullRequestInfo() async {
        let retired = LockIsolated<[TourStep]>([])
        var state = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        state.tourStep = .pullRequestInfo
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }

        await store.send(.infoToggled) { $0.isInfoOpen = true }
        await store.finish()

        #expect(retired.value == [.pullRequestInfo])
    }

    @Test("Opening the info card before the tour reaches it retires nothing", .tags(.guidedTour))
    func openingInfoCardOutOfOrderRetiresNothing() async {
        let retired = LockIsolated<[TourStep]>([])
        // `tourStep` is still `.welcome` — the tour has not walked here yet.
        let store = TestStore(initialState: .loaded(.pullRequest, focus: .diff)) {
            ReviewFeature()
        } withDependencies: {
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }

        await store.send(.infoToggled) { $0.isInfoOpen = true }
        await store.finish()

        #expect(retired.value.isEmpty, "opening the badge before its turn must not drop the step")
    }

    @Test("Closing the info card again retires nothing a second time", .tags(.guidedTour))
    func closingTheInfoCardRetiresNothing() async {
        let retired = LockIsolated<[TourStep]>([])
        var state = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        state.tourStep = .pullRequestInfo
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }

        await store.send(.infoToggled) { $0.isInfoOpen = true }
        await store.finish()
        #expect(retired.value == [.pullRequestInfo])

        await store.send(.infoToggled) { $0.isInfoOpen = false }
        await store.finish()
        #expect(retired.value == [.pullRequestInfo])
    }
}
