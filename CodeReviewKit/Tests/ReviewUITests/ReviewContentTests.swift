import ComposableArchitecture
import Foundation
import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

/// What `ReviewFeature` itself hands the chrome around the panes: the title band, the progress and
/// context steps, the detail area shown instead of a diff, and the pull request's notice banner and
/// verdict-overlay rows. The diff pane's own rows moved to `DiffContentTests` and the file pane's to
/// `FileTreeContentTests` alongside the six-feature split.
@Suite("Pane content")
@MainActor
struct ReviewContentTests {
    /// Written false before every test: a raw `ReviewFeature.State(review:)` construction reads
    /// it directly, and an exhaustive `TestStore` comparison does not reliably see a later
    /// override — `MarkAdvanceTests` is the suite that tests the switch itself.
    init() {
        resetMovesOnAfterMarking()
    }

    // MARK: - The title bands

    @Test("A clean working tree has no progress, no context steps and no file to name")
    func aCleanTreeHasNothingToTitle() {
        let state = ReviewFeature.State.loaded(.clean)

        #expect(state.hasNothingToReview)
        // A `0/0` beside an empty tree would be a progress bar for a review that does not exist,
        // and there is no diff to widen the context of.
        #expect(state.progress == nil)
        #expect(state.contextSteps == nil)
        #expect(state.fileHeader == nil)
    }

    @Test("The progress counts the files that carry a judgment against every changed file")
    func progressCountsJudgedFiles() async {
        let store = TestStore.marking(.loaded(.mixedChanges))

        #expect(store.state.hasNothingToReview == false)
        #expect(store.state.progress == ReviewProgressContent(viewed: 0, total: 2))

        await store.pressSpace()

        #expect(store.state.progress == ReviewProgressContent(viewed: 1, total: 2))
        // The progress row's own count, not a second tally that could disagree with it.
        #expect(store.state.progress?.viewed == store.state.fileTree.viewedFileCount)
    }

    @Test("Only the context steps the ladder still has are offered", .tags(.contextExpand))
    func contextStepsFollowTheLadder() {
        #expect(
            ReviewFeature.State.loaded(.mixedChanges, context: .lines(DiffContext.minimum)).contextSteps
                == DiffContextSteps(
                    canNarrow: false,
                    canWiden: true,
                    canShowWholeFile: true,
                    isShowingWholeFile: false
                )
        )
        #expect(
            ReviewFeature.State.loaded(.mixedChanges).contextSteps
                == DiffContextSteps(canNarrow: true, canWiden: true, canShowWholeFile: true, isShowingWholeFile: false)
        )
        // The whole file is off the ladder, so neither step is offered there — and its own
        // button stays live, because it is the way back to the default.
        #expect(
            ReviewFeature.State.loaded(.mixedChanges, context: .full).contextSteps
                == DiffContextSteps(canNarrow: false, canWiden: false, canShowWholeFile: true, isShowingWholeFile: true)
        )
    }

    @Test("The diff's title band names the file being reviewed and carries its pane's emphasis")
    func fileHeaderNamesTheSelection() async {
        let store = TestStore(initialState: .loaded(.mixedChanges)) { ReviewFeature() }

        #expect(
            store.state.fileHeader
                == FileHeaderContent(change: .modified, path: "docs/user-stories.md", isFocused: false)
        )

        await store.press(.l) { $0.setFocus(.diff) }

        // The band carries the focus emphasis, which is why it has to know (ADR-003).
        #expect(
            store.state.fileHeader
                == FileHeaderContent(change: .modified, path: "docs/user-stories.md", isFocused: true)
        )
    }

    @Test("The jump bar takes the path already broken into folders and a name")
    func fileHeaderSplitsThePath() {
        let nested = FileHeaderContent(
            change: .modified,
            path: "CodeReviewKit/Sources/CodeReviewKit/Theme/Theme.swift",
            isFocused: false
        )
        // A folder name repeats inside its own path often enough that the segments are only
        // addressable by position — which is what the bar's `ForEach` is keyed on.
        #expect(nested.folders == ["CodeReviewKit", "Sources", "CodeReviewKit", "Theme"])
        #expect(nested.name == "Theme.swift")

        let root = FileHeaderContent(change: .added, path: "README.md", isFocused: false)
        #expect(root.folders.isEmpty)
        #expect(root.name == "README.md")
    }

    @Test("The jump bar counts the selected file's threads, and says when one is the reviewer's own",
          .tags(.reviewComments))
    func fileHeaderCarriesTheCommentCount() throws {
        var state = ReviewFeature.State.loaded(.pullRequest)
        let file = try #require(state.selectedFileID)
        state.writeThreads([
            ReviewThread(id: "T1", path: file, anchor: .line(1, side: .new), comments: []),
            ReviewThread(
                id: "T2",
                path: file,
                anchor: .file,
                comments: [
                    ReviewThread.Comment(
                        id: "T2-c",
                        author: "me",
                        body: "unsent",
                        createdAt: Date(timeIntervalSince1970: 1_760_000_000),
                        isDraft: true
                    )
                ]
            ),
            ReviewThread(id: "T3", path: "somewhere/else.swift", anchor: .file, comments: [])
        ])

        // This file's own, never the review's: the other file's thread is the tree's business.
        #expect(state.fileHeader?.commentCount == 2)
        #expect(state.fileHeader?.hasDraft == true)
    }

    @Test("The copy confirmation belongs to the path it was copied from")
    func fileHeaderConfirmsOnlyTheCopiedPath() {
        var state = ReviewFeature.State.loaded(.mixedChanges)
        state.copiedPath = "docs/user-stories.md"

        #expect(
            state.fileHeader
                == FileHeaderContent(
                    change: .modified,
                    path: "docs/user-stories.md",
                    isFocused: false,
                    isPathCopied: true
                )
        )

        // Nothing clears the confirmation when the review moves on — the band simply stops
        // showing it, which is what keeps it attached to its own file.
        state.selectFile("README.md")
        #expect(state.fileHeader?.isPathCopied == false)
    }

    // MARK: - What the detail area shows instead of a diff

    @Test("A failure with nothing behind it is what the detail area shows instead of content")
    func aFailureWithNothingLoadedReplacesTheContent() async {
        let error = ReviewError.notARepository(path: "/demo")
        let store = TestStore(initialState: ReviewFeature.State(review: .demoRepository)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
        }

        await store.send(.onTask) { $0.isLoading = true }
        await store.receive(\.changedFilesResponse.failure) {
            $0.isLoading = false
            $0.loadFailure = error.localizedDescription
        }

        // Nothing ever loaded, so there is no content for a banner to sit beside (ADR-006).
        #expect(store.state.initialFailure == error.localizedDescription)
        #expect(store.state.updateFailure == nil)
    }

    @Test("A failed re-read is shown beside the review that is still on screen")
    func aFailureOverALoadedReviewSitsBesideIt() async {
        let error = ReviewError.commandFailed(command: "git diff", status: 128, message: "index.lock exists")
        var state = ReviewFeature.State(review: .demoRepository)
        state.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .emitting([.failure(error)])
        }

        await store.send(.onTask)
        await store.receive(\.changedFilesResponse.failure) {
            $0.loadFailure = error.localizedDescription
        }

        #expect(store.state.initialFailure == nil)
        #expect(store.state.updateFailure == error.localizedDescription)
        #expect(store.state.hasNothingToReview == false)
    }

    // MARK: - The pull request's chrome

    @Test(
        "The list's admission reaches the banner as the case it is, counts and all",
        arguments: [
            (ChangeSet.Notice.truncated(shown: 300, total: 742), NoticeContent.truncated(shown: 300, total: 742)),
            (.incrementalUnavailable, .incrementalUnavailable),
            (.noReviewYet, .noReviewYet),
            (.commentsUnavailable, .commentsUnavailable)
        ]
    )
    func theNoticeReachesTheBanner(notice: ChangeSet.Notice, content: NoticeContent) {
        var state = ReviewFeature.State(review: DemoRepository.pullRequest.ref)
        state.apply(ChangeSet(files: DemoRepository.pullRequest.changedFiles, notice: notice))

        // The banner is handed the semantic and the counts; the sentence it makes of them is the
        // view's, because that is a naming decision.
        #expect(state.noticeBanner == content)
    }

    @Test("An answer with nothing to admit renders no banner at all", .tags(.changeSetNotice))
    func noNoticeRendersNoBanner() {
        #expect(ReviewFeature.State.loaded(.pullRequest).noticeBanner == nil)
        #expect(ReviewFeature.State.loaded(.mixedChanges).noticeBanner == nil)
    }

    @Test(
        "The card carries the facts, the address and the description the host sent",
        .tags(.pullRequestInfo, .pullRequestLabels)
    )
    func theCardCarriesTheFacts() throws {
        var state = ReviewFeature.State.loaded(.pullRequest)
        // Nothing is up until it is asked for, and the badge is the only ask (ADR-008).
        #expect(state.pullRequestInfo == nil)
        #expect(state.pullRequestBadge == .open)
        // And the button is not offered before the read that would fill it has landed, which is
        // the same condition the ask itself is guarded by.
        #expect(ReviewFeature.State(review: DemoRepository.pullRequest.ref).pullRequestBadge == nil)

        state.toggleInfo()
        let content = try #require(state.pullRequestInfo)

        #expect(content.address == "JulianKahnert/CodeReview #42")
        #expect(content.facts == DemoRepository.pullRequest.facts)
        #expect(content.description.characters.isEmpty == false)
        // In the demo fixture's own order, not sorted.
        #expect(content.facts.labels.map(\.name) == ["bug", "seam", "needs-tests"])
    }

    @Test("A working tree offers no badge and has no card behind it", .tags(.pullRequestInfo))
    func aWorkingTreeHasNoCard() {
        var state = ReviewFeature.State.loaded(.mixedChanges)
        state.toggleInfo()

        // Absent rather than disabled: an affordance that could never act is not one (ADR-005).
        #expect(state.pullRequestBadge == nil)
        #expect(state.pullRequestInfo == nil)
    }

    @Test("The toolbar's decision glyph reads every state, and never over a working tree",
          .tags(.reviewDecisionInToolbar))
    func reviewDecisionBadgeReadsEveryState() {
        // A working tree has no verdict to show, in every state: before the first read, mid-refresh,
        // and after one has loaded — there is no pull request to have one.
        var workingTree = ReviewFeature.State(review: .demoRepository)
        #expect(workingTree.reviewDecisionBadge == nil)
        workingTree.isLoading = true
        #expect(workingTree.reviewDecisionBadge == nil)
        workingTree.isLoading = false
        workingTree.apply(ChangeSet(files: DemoRepository.mixedChanges.changedFiles))
        #expect(workingTree.reviewDecisionBadge == nil)

        // The first read of a pull request in flight.
        var asking = ReviewFeature.State(review: .demoPullRequest)
        asking.isLoading = true
        #expect(asking.reviewDecisionBadge == .asking)

        // ⌘R and the re-read a submitted verdict triggers read the same way, through `isAskingAgain`.
        var refreshing = ReviewFeature.State.loaded(.pullRequest)
        refreshing.isAskingAgain = true
        #expect(refreshing.reviewDecisionBadge == .asking)

        // Every decision the host can answer with.
        for decision in [
            PullRequestFacts.ReviewDecision.approved, .changesRequested, .reviewRequired, .none
        ] {
            var state = ReviewFeature.State(review: .demoPullRequest)
            state.apply(ChangeSet(files: [], pullRequest: facts(signals: signals(decision))))
            #expect(state.reviewDecisionBadge == .decided(decision))
        }

        // GraphQL refused the signals, though the pull request itself read fine.
        var unread = ReviewFeature.State(review: .demoPullRequest)
        unread.apply(ChangeSet(files: [], pullRequest: facts(signals: nil)))
        #expect(unread.reviewDecisionBadge == .unread)

        // A first read that failed has nothing to show either — there is no pull request yet.
        var failed = ReviewFeature.State(review: .demoPullRequest)
        failed.loadFailure = "refused"
        #expect(failed.reviewDecisionBadge == nil)
    }

    @Test("A description that does not parse is shown as the author wrote it", .tags(.pullRequestInfo))
    func anUnparseableDescriptionIsShownPlain() {
        let body = "Fixes [#80(https://example.com — an unbalanced link"
        let content = PullRequestInfoContent(
            address: "owner/repo #1",
            facts: facts(body: body),
            scrollSteps: 0
        )

        #expect(String(content.description.characters) == body)
    }

    @Test("Emphasis is read as emphasis, and an empty description stays empty", .tags(.pullRequestInfo))
    func markdownIsInterpreted() {
        let emphasised = PullRequestInfoContent(
            address: "owner/repo #1",
            facts: facts(body: "One **bold** word."),
            scrollSteps: 0
        )
        let none = PullRequestInfoContent(address: "owner/repo #1", facts: facts(body: ""), scrollSteps: 0)

        // The markers are gone because they became attributes; the card's placeholder is what an
        // empty description renders as, and that wording is the view's.
        #expect(String(emphasised.description.characters) == "One bold word.")
        #expect(none.description.characters.isEmpty)
    }

    private func facts(body: String = "", signals: PullRequestFacts.Signals? = nil) -> PullRequestFacts {
        PullRequestFacts(
            title: "A title",
            body: body,
            author: "octocat",
            baseBranch: "main",
            headBranch: "work",
            state: .open,
            signals: signals
        )
    }

    private func signals(_ decision: PullRequestFacts.ReviewDecision) -> PullRequestFacts.Signals {
        PullRequestFacts.Signals(reviewDecision: decision, mergeState: .clean, checks: .passing)
    }

    @Test("The verdict overlay's rows carry the choice under the cursor, and nothing while it is closed")
    func theVerdictRowsResolveTheChoice() {
        var state = ReviewFeature.State.loaded(.pullRequest)
        #expect(state.submit?.overlayContent == nil)

        state.submit = SubmitReviewFeature.State(review: state.review)
        // In the order `review.availableVerdicts` offers them for a pull request, so the overlay
        // and the value it submits cannot drift apart.
        #expect(state.submit?.overlayContent.choices == [
            SubmitPromptContent.Choice(verdict: .approve, selection: .unselected),
            SubmitPromptContent.Choice(verdict: .requestChanges, selection: .unselected),
            SubmitPromptContent.Choice(verdict: .comment, selection: .active)
        ])
        #expect(state.submit?.overlayContent.failure == nil)
        #expect(state.submit?.overlayContent.isSubmitting == false)

        state.submit?.moveVerdict(by: -1)
        #expect(state.submit?.overlayContent.choices.map(\.selection) == [.unselected, .active, .unselected])

        // The overlay says a verdict is on its way rather than offering a second `⏎` that would
        // be swallowed anyway (ADR-008). Request changes goes out wordless, the same as Approve.
        _ = state.submit?.beginSubmit()
        #expect(state.submit?.overlayContent.isSubmitting == true)
    }

    @Test(
        "The box under the verdicts says which text it holds and whether it may be left empty",
        .tags(.verdictComment)
    )
    func theVerdictBoxResolvesItsKindAndItsRule() {
        var workingTree = ReviewFeature.State.loaded(.mixedChanges)
        workingTree.submit = SubmitReviewFeature.State(review: workingTree.review)
        #expect(workingTree.submit?.overlayContent.message.kind == .commitMessage)
        #expect(workingTree.submit?.overlayContent.message.isRequired == true)

        var pullRequest = ReviewFeature.State.loaded(.pullRequest)
        pullRequest.submit = SubmitReviewFeature.State(review: pullRequest.review)
        #expect(pullRequest.submit?.overlayContent.message.kind == .reviewComment)
        // It starts on Comment, the one verdict that requires words.
        #expect(pullRequest.submit?.overlayContent.message.isRequired == true)

        // The rule follows the cursor: only Comment requires words, with nothing typed into it
        // either way — Request changes goes out wordless just like Approve.
        pullRequest.submit?.moveVerdict(by: -1)
        #expect(pullRequest.submit?.overlayContent.message.isRequired == false)

        pullRequest.submit?.moveVerdict(by: -1)
        #expect(pullRequest.submit?.overlayContent.message.isRequired == false)
    }
}
