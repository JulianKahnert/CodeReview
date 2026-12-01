import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import Models
import Testing

@testable import ReviewUI

/// The verdict overlay: stepping and submitting it, a refusal, cancelling, and what it gates
/// elsewhere in the review while it is up. Split out of `ReviewFeatureTests.swift` alongside the
/// six-feature split; the fixtures below it stay there, reachable module-wide.
@Suite("Submit review feature")
@MainActor
struct SubmitReviewFeatureTests {
    // MARK: - Submitting the review

    @Test(
        "⌘⏎ opens the verdict overlay, j steps it, ⏎ submits it and the overlay closes",
        .tags(.reviewVerdict)
    )
    func theVerdictIsSteppedAndSubmitted() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        #expect(store.state.submit?.choice == .comment)

        await store.press(.j)
        await store.settle()
        await store.press(.j)
        await store.settle()
        // Stops at the end instead of wrapping, exactly as every other motion in this app does.
        await store.press(.j)
        await store.settle()
        // GitHub refuses a wordless *Comment*, so the box is worded before the verdict goes out.
        await store.send(.submit(.messageChanged("Two lines are wrong")))
        await store.press(.return)
        await store.receive(\.submit.submitted)
        await store.settle()

        #expect(verdicts.value == [.comment])
        #expect(store.state.submit == nil)
        // The pane the overlay opened over is the pane it hands back to.
        #expect(store.state.focus == .diff)
    }

    @Test("A pull request's overlay starts on Comment, so a double ⌘⏎ approves nothing", .tags(.reviewVerdict))
    func aPullRequestDefaultsToCommentAndADoubleSubmitSendsNothing() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        #expect(store.state.submit?.choice == .comment)
        // The second ⌘⏎ of a double press: the wordless Comment is refused and nothing goes out.
        await store.press(.return, .command)
        await store.settle()
        #expect(verdicts.value.isEmpty)
    }

    @Test("Clicking a row chooses that verdict and sends nothing", .tags(.reviewVerdict))
    func clickingARowChoosesTheVerdict() async {
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .quiet
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        #expect(store.state.submit?.choice == .comment)

        await store.send(.submit(.verdictChosen(.requestChanges))) {
            $0.submit?.choice = .requestChanges
        }
        await store.send(.submit(.verdictChosen(.comment))) {
            $0.submit?.choice = .comment
        }
        await store.send(.submit(.verdictChosen(.approve))) {
            $0.submit?.choice = .approve
        }
        // Names a verdict, never sends one: nothing was submitted.
        #expect(store.state.submit?.isSubmitting == false)
    }

    @Test("A second ⏎ while the verdict is on its way submits nothing more")
    func aSecondReturnCannotSubmitTwice() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        // Held open, so the second press genuinely arrives while the first verdict is in flight:
        // an endpoint that answers at once would let the overlay close before the press lands,
        // and the case would prove nothing.
        let held = AsyncStream<Void>.makeStream()
        var client = ReviewAdapter.quiet
        client.conclude = { _, verdict, _ in
            verdicts.withValue { $0.append(verdict) }
            for await _ in held.stream {
                break
            }
        }
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = client
        }
        store.exhaustivity = .off

        // `skipReceivedActions()` alone here, never `settle()`/`finish()`: the confirm's own
        // effect is deliberately held open by `held`, and `finish()` would wait right through it
        // — `skipReceivedActions()` only advances what is already queued (`.confirmed`'s own
        // `beginSubmit()`), which does not wait on the submission it starts.
        await store.press(.return, .command)
        await store.skipReceivedActions(strict: false)
        await store.send(.submit(.verdictChosen(.approve)))
        await store.press(.return)
        await store.skipReceivedActions(strict: false)
        // The gate is closed until the answer lands, so this press is swallowed rather than
        // queued — `isSettlingEdit`'s rule, one feature over (ADR-010).
        await store.press(.return)
        held.continuation.finish()
        await store.receive(\.submit.submitted)
        await store.settle()

        #expect(verdicts.value == [.approve])
    }

    @Test("A refused submission shows the host's own words and keeps the overlay up")
    func aRefusedSubmissionKeepsTheOverlay() async {
        let error = ReviewError.commandFailed(
            command: "POST /graphql submitPullRequestReview",
            status: 422,
            message: "Can not approve your own pull request"
        )
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts, failure: error)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.send(.submit(.verdictChosen(.approve)))
        await store.press(.return)
        await store.receive(\.submit.submitted)

        #expect(store.state.submit?.failure == error.localizedDescription)
        #expect(store.state.submit?.overlayContent.failure == error.localizedDescription)

        // And it can be tried again: the gate opened when the refusal landed.
        await store.press(.return)
        await store.receive(\.submit.submitted)
        #expect(verdicts.value == [.approve, .approve])
    }

    @Test("Esc takes the overlay off, and every other key was inert while it was up")
    func escapeCancelsTheVerdict() async {
        var state = pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])
        state.markThroughSeam()
        // The unimplemented client fails this test loudly if any key reaches an endpoint.
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.press(.space)
        await store.settle()
        await store.press(.i)
        await store.settle()
        await store.press(.t)
        await store.settle()
        await store.press(.r)
        await store.settle()
        await store.press(.j, .control)
        await store.settle()
        await store.press(.questionMark)
        await store.settle()
        await store.press(.escape)
        await store.settle()

        #expect(store.state.focus == .diff)
        #expect(store.state.diff.editor.session == nil)
        #expect(store.state.diff.scrollTarget == nil)
        #expect(store.state.isHelpVisible == false)
        // The mark the review already carried is untouched: the overlay swallowed the press.
        #expect(store.state.diff.viewedHunkIDs == [0])
    }

    @Test("A verdict answered after the review moved on lands nowhere")
    func lateAnswersFromAReviewTheReviewerLeftAreIgnored() async throws {
        var state = pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])
        state.submit = SubmitReviewFeature.State(review: state.review)
        // The unimplemented client fails this test loudly if a stale answer restarts the read.
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off
        // `AppFeature` replaces the review non-nil → non-nil, so nothing cancels the effects the
        // pull request the reviewer left had in flight — and both answers name it.
        let elsewhereURL = try #require(URL(string: "https://github.com/octo/review/pull/99"))
        let elsewhere = ReviewRef.pullRequest(try #require(PullRequestLocator(url: elsewhereURL)))

        await store.send(.submit(.submitted(.success(()), review: elsewhere)))
        await store.settle()
        // The overlay belongs to the review that replaced it: a verdict submitted in the one before
        // must not take it off the screen — or claim this review has been submitted.
        #expect(store.state.submit != nil)

        let refusal = ReviewError.commandFailed(
            command: "POST /graphql submitPullRequestReview",
            status: 422,
            message: "Can not approve your own pull request"
        )
        await store.send(.submit(.submitted(.failure(refusal), review: elsewhere)))
        await store.settle()

        #expect(store.state.submit?.failure == nil)
    }

    @Test("⌘Z is off while the verdict overlay is up — a menu equivalent bypasses the keymap")
    func undoIsOffUnderTheVerdictOverlay() {
        var state = pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])
        state.diff.editor.pendingUndo = FileEdit(
            path: "a.txt",
            lines: 1..<2,
            replacement: ["original"],
            expecting: ["changed 1"],
            hasTrailingNewline: true
        )
        #expect(state.canUndoLastEdit)

        // ⌘Z fires ahead of the responder chain, so `dispatch(for:)` never sees it — the menu item
        // has to be the gate the overlay's other keys get from the reducer (ADR-008).
        state.submit = SubmitReviewFeature.State(review: state.review)
        #expect(state.canUndoLastEdit == false)

        state.submit = nil
        #expect(state.canUndoLastEdit)
    }

    // MARK: - The comment the verdict carries (issue #122)

    @Test("The comment typed on the card is what reaches the seam", .tags(.verdictComment))
    func theTypedCommentReachesTheSeam() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let messages = LockIsolated<[String]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts, messages: messages)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.send(.submit(.messageChanged("The retry evicts a task it no longer owns")))
        await store.press(.return)
        await store.receive(\.submit.submitted)
        await store.settle()

        #expect(verdicts.value == [.comment])
        #expect(messages.value == ["The retry evicts a task it no longer owns"])
    }

    @Test("Approve goes out with an empty box, and the seam is handed the empty string", .tags(.verdictComment))
    func approveGoesOutWordless() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let messages = LockIsolated<[String]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts, messages: messages)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.send(.submit(.verdictChosen(.approve)))
        await store.press(.return)
        await store.receive(\.submit.submitted)
        await store.settle()

        #expect(verdicts.value == [.approve])
        #expect(messages.value == [""])
    }

    @Test("Request changes goes out with an empty box too, the same as Approve", .tags(.verdictComment))
    func requestChangesGoesOutWordless() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let messages = LockIsolated<[String]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts, messages: messages)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.press(.k)
        await store.settle()
        #expect(store.state.submit?.choice == .requestChanges)

        await store.press(.return)
        await store.receive(\.submit.submitted)
        await store.settle()

        #expect(verdicts.value == [.requestChanges])
        #expect(messages.value == [""])
    }

    @Test("A wordless Comment puts the keyboard in the box", .tags(.verdictComment))
    func aWordlessCommentOpensTheBox() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let messages = LockIsolated<[String]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts, messages: messages)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.press(.j)
        await store.settle()
        await store.press(.j)
        await store.settle()
        #expect(store.state.submit?.choice == .comment)

        await store.press(.return)
        await store.settle()
        #expect(verdicts.value.isEmpty)
        #expect(store.state.submit?.isWritingComment == true)

        // ⌘⏎ is the press from inside the box, and the words are what let the verdict out.
        await store.send(.submit(.messageChanged("Two lines are wrong")))
        await store.press(.return, .command)
        await store.receive(\.submit.submitted)
        await store.settle()

        #expect(verdicts.value == [.comment])
        #expect(messages.value == ["Two lines are wrong"])
    }

    @Test("The card's buttons act from inside the box too, and Submit still needs the words",
          .tags(.verdictComment))
    func theButtonsActFromInsideTheBox() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let messages = LockIsolated<[String]>([])
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts, messages: messages)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.press(.j)
        await store.settle()
        await store.press(.j)
        await store.send(.submit(.writingChanged(true)))
        await store.settle()
        #expect(store.state.submit?.choice == .comment)

        // The button's own press, which is what the pointer sends: no key stands for it from in
        // here, where `↩` is a newline (issue #122).
        await store.send(.submit(.confirmed))
        await store.settle()
        #expect(verdicts.value.isEmpty, "the reducer's guard, not the disabled button, is what refuses")

        await store.send(.submit(.messageChanged("Two lines are wrong")))
        await store.send(.submit(.confirmed))
        await store.receive(\.submit.submitted)
        await store.settle()

        #expect(verdicts.value == [.comment])
        #expect(messages.value == ["Two lines are wrong"])
    }

    @Test("Cancel takes the whole card off in one click, from inside the box", .tags(.verdictComment))
    func cancelClosesTheCardFromInsideTheBox() async {
        let store = TestStore(initialState: pullRequest(reviewing: [file("a.txt", changing: ["changed 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .quiet
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.send(.submit(.writingChanged(true)))
        await store.settle()

        // `Esc` unwinds one ring at a time and would leave the card up; the word on the button
        // says otherwise, so it is what the pointer sends.
        await store.send(.submit(.cancelRequested))
        await store.settle()
        #expect(store.state.submit == nil)
        #expect(store.state.focus == .diff)
    }

    // MARK: - Approving a working tree (the conclude ADR)

    @Test("Approving a working tree offers one verdict, with a commit-message box", .tags(.conclude))
    func approvingAWorkingTreeOffersOneVerdict() async {
        let store = TestStore(initialState: ReviewFeature.State.loaded(.mixedChanges, focus: .diff)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .quiet
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()

        #expect(store.state.submit?.overlayContent.choices.map(\.verdict) == [.approve])
        #expect(store.state.submit?.overlayContent.message.kind == .commitMessage)
        #expect(store.state.submit?.overlayContent.message.text.isEmpty == true)
    }

    /// The box is a native text control the reducer knows nothing about: a plain `⏎` there is a
    /// newline, not a confirm. ⌘⏎ has to still reach the reducer and confirm the overlay's choice,
    /// the same as a bare `⏎` does over a pull request with nothing to swallow it (Q1 of the
    /// re-check).
    @Test("⌘⏎ also confirms the verdict overlay once it is open, not only a bare ⏎", .tags(.conclude))
    func commandReturnConfirmsTheOverlayTooOnceItIsOpen() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let store = TestStore(initialState: ReviewFeature.State.loaded(.mixedChanges, focus: .diff)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .submitting(verdicts)
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        #expect(store.state.submit?.overlayContent.message.kind == .commitMessage)

        // A commit has to be worded, so the second press only reaches `conclude` once the box
        // holds one (issue #122).
        await store.send(.submit(.messageChanged("approved"))) { $0.submit?.message = "approved" }
        await store.press(.return, .command)
        await store.receive(\.submit.submitted)
        await store.settle()

        #expect(verdicts.value == [.approve])
        #expect(store.state.submit == nil)
    }

    @Test(
        "Approving commits the index, and the live re-read that follows shows the empty result",
        .tags(.conclude)
    )
    func approvingRunsTheLiveReReadAfterward() async {
        let verdicts = LockIsolated<[ReviewVerdict]>([])
        let messages = LockIsolated<[String]>([])
        let store = TestStore(initialState: ReviewFeature.State.loaded(.mixedChanges, focus: .diff)) {
            ReviewFeature()
        } withDependencies: {
            // Two states: the review as it stood, then the empty tree a commit leaves — the same
            // shape the real FSEvents-triggered re-read answers with once the index equals `HEAD`.
            $0.reviewAdapter = .demo(.mixedChanges, .clean, reviews: { verdict, message in
                verdicts.withValue { $0.append(verdict) }
                messages.withValue { $0.append(message) }
            })
        }
        store.exhaustivity = .off

        await store.press(.return, .command)
        await store.settle()
        await store.send(.submit(.messageChanged("approved"))) { $0.submit?.message = "approved" }
        await store.press(.return)
        await store.receive(\.submit.submitted)
        await store.receive(\.changedFilesResponse.success)
        await store.settle()

        #expect(verdicts.value == [.approve])
        // The card-to-`conclude` path, asserted rather than assumed: regressing the message to
        // "" here would still leave every other assertion in this file green.
        #expect(messages.value == ["approved"])
        // The correct end state, not a bug to route around: nothing is left to review once the
        // index the commit read from is what `HEAD` now is too.
        #expect(store.state.files.isEmpty)
        #expect(store.state.submit == nil)
    }
}
