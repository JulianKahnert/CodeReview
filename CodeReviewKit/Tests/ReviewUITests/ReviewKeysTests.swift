import ComposableArchitecture
import ConcurrencyExtras
import Models
import ReviewAdapterDemo
import SwiftUI
import Testing

@testable import ReviewUI

/// The keymap on its own: what a key means, and whether the review answers to it at all.
/// `ReviewKeyboardUITests` proves the same table through real `NSEvent`s — this suite is what
/// makes the rows themselves cheap to state, the ones no test keyboard can send included
/// (ADR-008).
@Suite("Review keys")
@MainActor
struct ReviewKeysTests {
    /// Written false before every test: `reviewing(_:)`'s own override does not survive an
    /// exhaustive `TestStore` comparison reliably, but a write here, ahead of the test body, does
    /// — `MarkAdvanceTests` is the suite that tests the switch itself.
    init() {
        resetMovesOnAfterMarking()
    }

    @Test("Every key the table names is a key SwiftUI is asked to deliver, and the other way round")
    func theTableAndTheBoundSetAgree() {
        #expect(KeyInput.bound.count == KeyInput.Key.allCases.count)
        for key in KeyInput.Key.allCases {
            #expect(KeyInput.bound.contains(key.keyEquivalent))
        }
        // A key delivered with no row behind it would be swallowed as `.ignored` for ever —
        // a binding that does nothing, and the one thing this table could not tell you.
        #expect(Set(ReviewFeature.keymap.keys.map(\.key)) == Set(KeyInput.Key.allCases))
    }

    @Test(
        "Each key stands for the one thing it stands for",
        arguments: [
            (KeyInput(.j), ReviewFeature.KeyDispatch.motion(.next)),
            (KeyInput(.downArrow), .motion(.next)),
            (KeyInput(.k), .motion(.previous)),
            (KeyInput(.upArrow), .motion(.previous)),
            (KeyInput(.l), .motion(.descend)),
            (KeyInput(.rightArrow), .motion(.descend)),
            (KeyInput(.h), .motion(.ascend)),
            (KeyInput(.leftArrow), .motion(.ascend)),
            (KeyInput(.escape), .motion(.ascend)),
            (KeyInput(.return), .returnKeyPressed),
            (KeyInput(.space), .markToggled),
            (KeyInput(.i), .editStarted),
            (KeyInput(.t), .todoStarted),
            (KeyInput(.f), .filterToggled),
            (KeyInput(.questionMark), .helpToggled),
            (KeyInput(.o), .openRequested),
            (KeyInput(.j, .control), .scroll(.down)),
            (KeyInput(.downArrow, .control), .scroll(.down)),
            (KeyInput(.k, .control), .scroll(.up)),
            (KeyInput(.upArrow, .control), .scroll(.up))
        ]
    )
    func aKeyMeansOneThing(input: KeyInput, dispatch: ReviewFeature.KeyDispatch) {
        let state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)

        #expect(state.dispatch(for: input) == dispatch)
        #expect(state.handles(input))
    }

    @Test(
        "A modified key is a different key, and one with no row travels on",
        arguments: [
            // ⌘-combinations belong to the menu bar: swallowed here, Edit ▸ Undo would never
            // fire (ADR-008, ADR-010).
            KeyInput(.j, .command),
            KeyInput(.i, .command),
            KeyInput(.space, .command),
            KeyInput(.escape, .command),
            KeyInput(.j, .option),
            // Control turns `j`/`k` and the arrows into the half page, so a *third* modifier
            // on top is a key of its own again and reaches nothing (ADR-008).
            KeyInput(.j, [.control, .command]),
            KeyInput(.k, [.control, .option]),
            KeyInput(.downArrow, [.control, .command]),
            KeyInput(.space, .control),
            KeyInput(.escape, .control)
        ]
    )
    func anUnboundCombinationIsIgnored(input: KeyInput) {
        let state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)

        #expect(state.dispatch(for: input) == nil)
        #expect(state.handles(input) == false)
    }

    @Test("Only the modifiers that change what a key means are part of the key")
    func shiftAndTheArrowFlagsAreNotPartOfAKey() {
        // `←` arrives with the numeric-pad and function flags set; every row would otherwise
        // have to tolerate each of them by name.
        #expect(KeyInput.Modifiers(EventModifiers([.shift, .capsLock, .numericPad])).isEmpty)
        #expect(KeyInput.Modifiers(EventModifiers([.control, .shift])) == .control)
        #expect(KeyInput.Modifiers(EventModifiers([.command, .option])) == [.command, .option])
    }

    @Test("A shifted cap is the same key, and an unnamed one is no key at all")
    func keysAreReadCaseFolded() {
        #expect(KeyInput.Key("j") == .j)
        #expect(KeyInput.Key("J") == .j)
        #expect(KeyInput.Key(.leftArrow) == .leftArrow)
        #expect(KeyInput.Key("q") == nil)
    }

    @Test(
        "Every review key is inert while typing, except the two that leave the session",
        arguments: KeyInput.Key.allCases
    )
    func insertSwallowsEverythingButTheKeysThatLeaveIt(key: KeyInput.Key) {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        #expect(state.focus == .insert)

        // `.ignored` is the only answer that lets a keystroke reach the text view (ADR-010), so
        // `←`/`h` move the caret rather than leaving insert — and `?` is typed literally.
        #expect(state.handles(KeyInput(key)) == (key == .escape))
        // ⌘⏎ writes the buffer, and it is live over a *working tree*: insert is the working tree's
        // surface, so the save cannot be gated on the review being a pull request (ADR-010).
        #expect(state.isPullRequest == false)
        #expect(state.dispatch(for: KeyInput(.return, [.command])) == .saveRequested)
    }

    // MARK: - The shortcuts layer (ADR-008)

    @Test(
        "The overlay silences every key but the two that take it off again",
        arguments: KeyInput.Key.allCases
    )
    func theOverlaySwallowsEverythingButItsOwnExits(key: KeyInput.Key) {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        state.toggleHelp()

        // The scroll pair is what makes this a guard in `dispatch(for:)` rather than in
        // `apply(_ motion:)`: it deliberately bypasses the reducer, so a motion-only guard
        // let the diff move behind the backdrop while the bar claimed `esc` was the one live
        // key.
        let exits: Set<KeyInput.Key> = [.escape, .h, .leftArrow, .questionMark]
        #expect(state.handles(KeyInput(key)) == exits.contains(key))
    }

    @Test("? opens the layer, and both of its exits close it again", arguments: [
        KeyInput.Key.questionMark, .escape, .h, .leftArrow
    ])
    func theLayerOpensAndCloses(exit: KeyInput.Key) async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }

        await store.press(.questionMark) { $0.isHelpVisible = true }
        await store.press(exit) { $0.isHelpVisible = false }
        // `ascend` spends the press on the overlay: the pane it returns to is the one it left.
        #expect(store.state.focus == .diff)
    }

    @Test("A held key repeats, except where one press must move exactly one layer")
    func onlyLayerCrossingKeysRefuseTheRepeat() {
        let state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)

        for (input, dispatch) in ReviewFeature.keymap {
            #expect(state.handles(input, repeated: true) == dispatch.repeats)
        }
        // Named rather than only derived, so a new row cannot quietly join the discrete pair.
        #expect(state.handles(KeyInput(.escape), repeated: true) == false)
        #expect(state.handles(KeyInput(.questionMark), repeated: true) == false)
        // A held `o` would relaunch Xcode or the browser on every auto-repeat.
        #expect(state.handles(KeyInput(.o), repeated: true) == false)
        #expect(state.handles(KeyInput(.j), repeated: true))
        #expect(state.handles(KeyInput(.j, .control), repeated: true))
    }

    // MARK: - The filter (issue #109)

    @Test(
        "f is live in all three modes and inert under every layer",
        .tags(.fileFilter),
        arguments: [ReviewFeature.Focus.fileList, .diff, .lines]
    )
    func theFilterIsLiveInEveryMode(focus: ReviewFeature.Focus) {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: focus == .lines ? .diff : focus)
        if focus == .lines {
            state.diff.enterLineLayer()
            state.setFocus(.lines)
        }

        #expect(state.dispatch(for: KeyInput(.f)) == .filterToggled)
        // A held `f` would flicker the list between two shapes, the reason `r` and `?` refuse it.
        #expect(state.handles(KeyInput(.f), repeated: true) == false)
    }

    @Test("f is inert under every layer, so the press travels on", .tags(.fileFilter))
    func theFilterIsInertUnderALayer() {
        var help = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        help.toggleHelp()
        #expect(help.handles(KeyInput(.f)) == false)

        var insert = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        insert.enterInsert(todo: false)
        insert.setFocus(.insert)
        #expect(insert.handles(KeyInput(.f)) == false)

        var comments = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        comments.diff.toggleComments()
        #expect(comments.handles(KeyInput(.f)) == false)

        var info = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        info.toggleInfo()
        #expect(info.handles(KeyInput(.f)) == false)

        var verdict = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        verdict.submit = SubmitReviewFeature.State(review: verdict.review)
        #expect(verdict.handles(KeyInput(.f)) == false)
    }

    @Test("f is bound over a pull request too, and reads the host's own viewed state", .tags(.fileFilter))
    func theFilterIsBoundOverAPullRequest() async {
        var viewed = changed("a.txt")
        viewed.isViewed = true
        var state = pullRequest(reviewing: [viewed, changed("b.txt")], focus: .fileList)
        state.selectFile("b.txt")
        let store = TestStore(initialState: state) { ReviewFeature() }

        #expect(store.state.isPullRequest)
        await store.press(.f) { $0.fileTree.toggleFilter() }

        // *Viewed* on a pull request is GitHub's own checkbox, which is what the seam answers with.
        #expect(store.state.fileTree.fileOrder == ["b.txt"])
    }

    // MARK: - The search layer (issue #183)

    @Test("/ opens the field, and Esc clears it and closes it again", .tags(.fileSearch))
    func theSearchOpensAndEscClosesIt() async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .fileList)) { ReviewFeature() }

        await store.press(.slash) { $0.fileTree.startSearch() }
        #expect(store.state.fileTree.isSearching)

        await store.press(.escape) { $0.fileTree.endSearch(clearing: true) }
        #expect(store.state.fileTree.isSearching == false)
        #expect(store.state.fileTree.searchQuery.isEmpty)
        // `ascend` spent the press on the field: the review stays open.
        #expect(store.state.focus == .fileList)
    }

    @Test("↩ closes the field and keeps the query", .tags(.fileSearch))
    func returnClosesTheFieldAndKeepsTheQuery() async {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        state.fileTree.startSearch()
        state.fileTree.setSearchQuery("swift")
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.return) { $0.fileTree.endSearch(clearing: false) }

        #expect(store.state.fileTree.isSearching == false)
        #expect(store.state.fileTree.searchQuery == "swift")
    }

    @Test("Esc from a search does not leave the review", .tags(.fileSearch))
    func escapeFromASearchDoesNotLeaveTheReview() async {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        state.fileTree.startSearch()
        let store = TestStore(initialState: state) { ReviewFeature() }

        // No `.delegate.leftForChooser`: the field, not the outermost ring, answers this press.
        await store.press(.escape) { $0.fileTree.endSearch(clearing: true) }
    }

    @Test(
        "While the field is up every other review key is silent, so the press travels on as typing",
        .tags(.fileSearch),
        arguments: KeyInput.Key.allCases
    )
    func theSearchSwallowsEverythingButItsOwnExits(key: KeyInput.Key) {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        state.fileTree.startSearch()

        let exits: Set<KeyInput.Key> = [.escape, .return]
        #expect(state.handles(KeyInput(key)) == exits.contains(key))
    }

    @Test("A held / does not re-open the field", .tags(.fileSearch))
    func aHeldSlashDoesNotRepeat() {
        let state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        #expect(state.handles(KeyInput(.slash), repeated: true) == false)
    }

    @Test(
        "/ is live in all three modes",
        .tags(.fileSearch),
        arguments: [ReviewFeature.Focus.fileList, .diff, .lines]
    )
    func theSearchIsLiveInEveryMode(focus: ReviewFeature.Focus) {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: focus == .lines ? .diff : focus)
        if focus == .lines {
            state.diff.enterLineLayer()
            state.setFocus(.lines)
        }

        #expect(state.dispatch(for: KeyInput(.slash)) == .searchStarted)
    }

    @Test("/ is inert under every layer, so the press travels on", .tags(.fileSearch))
    func theSearchIsInertUnderALayer() {
        var help = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        help.toggleHelp()
        #expect(help.handles(KeyInput(.slash)) == false)

        var insert = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        insert.enterInsert(todo: false)
        insert.setFocus(.insert)
        #expect(insert.handles(KeyInput(.slash)) == false)

        var comments = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        comments.diff.toggleComments()
        #expect(comments.handles(KeyInput(.slash)) == false)

        var info = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        info.toggleInfo()
        #expect(info.handles(KeyInput(.slash)) == false)

        var verdict = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        verdict.submit = SubmitReviewFeature.State(review: verdict.review)
        #expect(verdict.handles(KeyInput(.slash)) == false)
    }

    @Test("Pressing / again while the field is already up is a non-event", .tags(.fileSearch))
    func aSecondSlashWhileSearchingIsANonEvent() async {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        state.fileTree.startSearch()
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.slash)
    }

    // MARK: - Leaving the review (issue #120)

    @Test("Esc at the outermost ring delegates leaving the review", .tags(.leaveReview))
    func escapeFromFileListLeavesTheReview() async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .fileList)) { ReviewFeature() }

        await store.press(.escape)
        await store.receive(\.delegate.leftForChooser)
    }

    @Test("The shortcuts overlay still spends the press on itself rather than leaving", .tags(.leaveReview))
    func escapeUnderTheOverlayDoesNotLeave() async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .fileList)) { ReviewFeature() }

        await store.press(.questionMark) { $0.isHelpVisible = true }
        await store.press(.escape) { $0.isHelpVisible = false }
    }

    @Test("Esc from the diff pane still unwinds one ring rather than leaving", .tags(.leaveReview))
    func escapeFromDiffUnwindsOneRingInstead() async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }

        await store.press(.escape) { $0.setFocus(.fileList) }
    }

    @Test(
        "h and ← stay in the review at the outermost ring — only Esc leaves",
        .tags(.leaveReview),
        arguments: [KeyInput.Key.h, .leftArrow]
    )
    func theLetterKeysDoNotLeaveTheReview(key: KeyInput.Key) async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .fileList)) { ReviewFeature() }

        await store.press(key)
    }

    // MARK: - The guided tour's welcome card

    @Test(
        "The welcome card silences every key but Esc",
        .tags(.guidedTour),
        arguments: KeyInput.Key.allCases
    )
    func theWelcomeCardSwallowsEverythingButEscape(key: KeyInput.Key) {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        state.tourStep = .welcome

        #expect(state.handles(KeyInput(key)) == (key == .escape))
    }

    @Test("Esc under the welcome card retires it rather than ascending", .tags(.guidedTour))
    func escapeUnderTheWelcomeCardRetiresIt() async {
        let retired = LockIsolated<[TourStep]>([])
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        state.tourStep = .welcome
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.guidedTour.retire = { step in retired.withValue { $0.append(step) } }
        }

        #expect(store.state.dispatch(for: KeyInput(.escape)) == .tourDismissed)
        await store.press(.escape)
        await store.finish()

        #expect(retired.value == [.welcome])
        // Nothing else moved: the card is TipKit's to take down, through the next
        // `tourStepChanged`, not this press's to clear directly.
        #expect(store.state.focus == .fileList)
        #expect(store.state.tourStep == .welcome)
    }

    @Test("Once the tour has moved on, every key behaves normally again", .tags(.guidedTour))
    func normalKeysReturnOnceTheCardIsGone() async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .fileList)) {
            ReviewFeature()
        } withDependencies: {
            $0.guidedTour.retire = { _ in }
        }

        await store.send(.tourStepChanged(.fileMode)) {
            $0.tourStep = .fileMode
            $0.syncTourAnchor()
        }
        await store.press(.l) { $0.setFocus(.diff) }
        await store.finish()
    }

    // MARK: - The pull request's two keys

    @Test("`r` stands for the pull request's range toggle, and for nothing over a working tree")
    func theRangeToggleKeyIsGatedOnWhatIsUnderReview() {
        let input = KeyInput(.r)
        let pullRequest = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        let workingTree = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)

        #expect(pullRequest.isPullRequest)
        #expect(pullRequest.dispatch(for: input) == .rangeToggled)
        // Not a key the review answers to at all over a working tree, so the press travels on —
        // and the gate is in `dispatch(for:)`, which the half page cannot bypass (ADR-008).
        #expect(workingTree.dispatch(for: input) == nil)
        #expect(workingTree.handles(input) == false)
        // Neither repeats: a held toggle would flicker the diff between two questions.
        #expect(pullRequest.handles(input, repeated: true) == false)
    }

    @Test("⌘⏎ stands for the one verdict each kind of review has (the conclude ADR)")
    func theSubmitKeyAnswersOverBothKinds() {
        let input = KeyInput(.return, [.command])
        let pullRequest = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        let workingTree = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)

        // A pull request offers all three verdicts; a working tree's own reviewer is its author,
        // with approve its one terminal act — but the key that opens the card is the same either
        // way, since `availableVerdicts` is what the card itself reads to decide how many rows.
        #expect(pullRequest.dispatch(for: input) == .submitStarted)
        #expect(workingTree.dispatch(for: input) == .submitStarted)
        // Neither repeats: a submit is a deliberate act (ADR-008's repeat logic).
        #expect(pullRequest.handles(input, repeated: true) == false)
        #expect(workingTree.handles(input, repeated: true) == false)
    }

    @Test("⌘⏎ saves what is open, and submits the review only when nothing is")
    func theSaveKeyIsResolvedByWhatIsOpen() {
        let save = KeyInput(.return, [.command])
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 2)])

        // Nothing open: the key the reference describes under *Pull request* (ADR-008).
        #expect(state.dispatch(for: save) == .submitStarted)

        state.diff.toggleComments()
        state.diff.comments?.openDraft(replying: false, seedingHunk: nil, at: 1)
        #expect(state.dispatch(for: save) == .saveRequested)

        // And back: a saved draft leaves the layer up with nothing to save, where the key is the
        // layer's to silence rather than the verdict's to open.
        _ = state.diff.comments?.closeDraft()
        #expect(state.dispatch(for: save) == nil)
    }

    @Test(
        "The verdict overlay answers to the navigation keys and silences the rest",
        arguments: KeyInput.Key.allCases
    )
    func theVerdictOverlaySwallowsEverythingElse(key: KeyInput.Key) {
        var state = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        state.submit = SubmitReviewFeature.State(review: state.review)

        // `j`/`k` step the choice, `↩` confirms, `Esc`/`h`/`←` cancel. The mark, a session, the
        // range toggle and `?` are all silent — the layer may silence a dispatch but never
        // re-mean a key (ADR-008).
        let answers: Set<KeyInput.Key> = [.j, .k, .downArrow, .upArrow, .return, .escape, .h, .leftArrow]
        #expect(state.handles(KeyInput(key)) == answers.contains(key))
        // The half page must not scroll behind the card.
        #expect(state.handles(KeyInput(.j, .control)) == false)
        // ⌘⏎ is not a second prompt — it is `↩`'s own confirm, for the message field's sake
        // (Q1 of the re-check): the field swallows a bare `⏎` as a newline, so ⌘⏎ has to still
        // reach the reducer and answer here exactly as `↩` does.
        #expect(state.handles(KeyInput(.return, [.command])) == true)
    }

    // MARK: - The pull request's card (issue #80)

    @Test(
        "The card takes the three keys it answers to and silences the rest",
        arguments: KeyInput.Key.allCases
    )
    func theInfoCardSwallowsEverythingElse(key: KeyInput.Key) {
        var state = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        state.toggleInfo()
        #expect(state.isInfoVisible)

        // `j`/`k` step its description and `Esc`/`h`/`←` take it off. Everything else is silent —
        // the half page below above all, which deliberately bypasses the reducer (ADR-008).
        let answers: Set<KeyInput.Key> = [.j, .k, .downArrow, .upArrow, .escape, .h, .leftArrow]
        #expect(state.handles(KeyInput(key)) == answers.contains(key))
        #expect(state.handles(KeyInput(.j, .control)) == false)
        #expect(state.handles(KeyInput(.return, [.command])) == false)
    }

    @Test("A card asked for before the facts arrived silences nothing", .tags(.pullRequestInfo))
    func anUnansweredCardIsNoLayer() {
        var state = ReviewFeature.State(review: DemoRepository.pullRequest.ref)
        state.setFocus(.diff)
        state.toggleInfo()

        // The ask stands, but there is nothing to read yet — so the keyboard is not taken and the
        // review goes on answering.
        #expect(state.isInfoOpen)
        #expect(state.isInfoVisible == false)
        #expect(state.handles(KeyInput(.space)))
        // Which is why the toolbar does not offer the button in this state either: the badge and the
        // ask it sends agree about when there is something to open.
        #expect(state.pullRequestBadge == nil)
    }

    @Test("The card opens on the badge alone, scrolls with j/k and closes with Esc", .tags(.pullRequestInfo))
    func theCardOpensScrollsAndCloses() async {
        let store = TestStore(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }

        // No key opens it: the badge is the one way in (ADR-008).
        #expect(store.state.dispatch(for: KeyInput(.questionMark)) == .helpToggled)
        await store.send(.infoToggled) { $0.isInfoOpen = true }
        await store.press(.j) { $0.stepInfoScroll(by: 1) }
        await store.press(.k) { $0.stepInfoScroll(by: -1) }
        // Never below zero: the card spends the count as a delta, and one run negative would owe
        // presses back before it moved again.
        await store.press(.k)
        #expect(store.state.infoScrollSteps == 0)

        await store.press(.escape) { $0.isInfoOpen = false }
        // `ascend` spent the press on the card: the pane it returns to is the one it left.
        #expect(store.state.focus == .diff)
    }

    @Test("A read with no pull request behind it takes the ask down with the card", .tags(.pullRequestInfo))
    func theCardStopsBeingAskedForWhenItsFactsGo() async {
        let store = TestStore(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }
        store.exhaustivity = .off

        await store.send(.infoToggled) { $0.isInfoOpen = true }
        // The read that answers with no facts — a working tree, a pull request the host stopped
        // reporting. The card goes; an ask left standing would put it back on the next read.
        await store.send(.changedFilesResponse(.success(ChangeSet(files: []))))

        #expect(store.state.isInfoVisible == false)
        #expect(store.state.isInfoOpen == false)
    }

    @Test("Neither card opens over the other", .tags(.pullRequestInfo))
    func theTwoCardsRefuseToStack() async {
        let store = TestStore(initialState: .loaded(.pullRequest, focus: .diff)) { ReviewFeature() }

        await store.send(.infoToggled) { $0.isInfoOpen = true }
        // The Help menu item reaches the reducer without going through the keymap, so the guard
        // has to be here rather than in `dispatch(for:)` (ADR-008).
        await store.send(.helpToggled)
        await store.send(.infoToggled) { $0.isInfoOpen = false }
        await store.send(.helpToggled) { $0.isHelpVisible = true }
        await store.send(.infoToggled)
        #expect(store.state.isInfoOpen == false)
    }

    @Test("The bar's row follows the layer the keyboard is in", .tags(.hintBar))
    func theHintContextFollowsFocus() {
        var state = ReviewFeature.State.loaded(.mixedChanges)
        #expect(state.hintContext == .fileList)

        state.setFocus(.diff)
        #expect(state.hintContext == .diff)

        state.enterInsert(todo: false)
        state.setFocus(.insert)
        #expect(state.hintContext == .diffInsert)

        var help = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        help.toggleHelp()
        // The overlay outranks the pane underneath it: while it is up, the keyboard is driving
        // neither pane (ADR-008).
        #expect(help.hintContext == .help)
    }

    @Test("The verdict prompt takes the row from every layer under it", .tags(.hintBar))
    func theVerdictPromptOutranksTheRest() {
        var state = ReviewFeature.State.loaded(.pullRequest, focus: .diff)
        state.submit = SubmitReviewFeature.State(review: state.review)
        #expect(state.hintContext == .verdict)

        // The two can never be up together — `?` is not in `actsOnSubmitPrompt` — so a state
        // carrying both is one only a test can build, and the innermost layer still wins.
        state.toggleHelp()
        #expect(state.hintContext == .verdict)

        // The box inside the card is a ring further in, and it takes the row the same way.
        state.submit?.setWriting(true)
        #expect(state.hintContext == .verdictComment)
    }

    @Test("The menu path is the key's row, and it is silent while typing")
    func theMenuPathFollowsTheSameRule() async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .diff)) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .demo(.mixedChanges)
        }
        store.exhaustivity = .off

        await store.send(.helpToggled) { $0.isHelpVisible = true }
        await store.send(.helpToggled) { $0.isHelpVisible = false }

        await store.press(.i)
        await store.settle()
        #expect(store.state.focus == .insert)
        // Every review key is already inert in a session, so a listing of them would advertise
        // nothing that works — and `Esc` would owe two answers at once (ADR-008).
        await store.send(.helpToggled)
        #expect(store.state.isHelpVisible == false)
    }

    // MARK: - Through the store

    @Test("The key, not its meaning: the store maps the press and then acts on it")
    func theStoreMapsThePress() async {
        let store = TestStore.marking(.loaded(.mixedChanges))

        await store.press(.l) { $0.setFocus(.diff) }
        await store.press(.j)
        await store.receive(\.diff.nextAtomRequested) { $0.diff.highlight(1) }
        await store.pressSpace()
        await store.press(.return)
        await store.receive(\.diff.foldToggled) { $0.diff.toggleHighlightedFold() }
        await store.press(.h) { $0.setFocus(.fileList) }
    }

    @Test("A key with no row changes nothing")
    func anUnboundPressIsANonEvent() async {
        let store = TestStore(initialState: .loaded(.mixedChanges, focus: .diff)) { ReviewFeature() }

        await store.press(.j, .command)
        await store.press(.space, .control)
        await store.press(.i, .option)
    }

    @Test("Ctrl-j scrolls the pane and leaves the review where it was")
    func theScrollIsARequest() async {
        // A file long enough that two steps of twenty rows do not both clamp to the last one:
        // the claim below is that a second press is a second scroll.
        let store = TestStore(initialState: .loaded(.swiftSource, focus: .diff)) { ReviewFeature() }

        await store.press(.j, .control)
        await store.receive(\.diff.scrollRequested) { $0.diff.requestScroll(.down) }
        // A second press in the same direction is a second scroll, not a repeat of the first.
        await store.press(.j, .control)
        await store.receive(\.diff.scrollRequested) { $0.diff.requestScroll(.down) }
        await store.press(.k, .control)
        await store.receive(\.diff.scrollRequested) { $0.diff.requestScroll(.up) }
        // The arrows are the same row by another cap, and Control is what separates the half
        // page from the hunk step: bare `↓` is still a motion.
        await store.press(.downArrow, .control)
        await store.receive(\.diff.scrollRequested) { $0.diff.requestScroll(.down) }
        await store.press(.upArrow, .control)
        await store.receive(\.diff.scrollRequested) { $0.diff.requestScroll(.up) }

        // The reviewer's place in the review is the hunk, and a scroll is not a motion (ADR-008).
        #expect(store.state.diff.highlightedHunkID == 0)
        #expect(store.state.focus == .diff)
    }

    @Test("Esc through the editor's own route leaves the session and writes nothing")
    func escapeFromTheEditorDiscardsAndExits() async {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        // The unimplemented `write` fails this test loudly if the press writes anything.
        let store = TestStore(initialState: state) { ReviewFeature() }

        // `HunkEditor.onEscape` sends the press, not the meaning — the same row of the table
        // the key chain would have hit (ADR-008). It crosses `EditorFeature`'s own delegate,
        // so this is asserted non-exhaustively.
        store.exhaustivity = .off
        await store.press(.escape)
        await store.finish()
        await store.skipReceivedActions()

        #expect(store.state.focus == .diff)
        #expect(store.state.diff.editor.session == nil)
    }

    @Test("A press the view would not send cannot touch the session either")
    func insertIsInertThroughTheStore() async {
        var state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)
        state.enterInsert(todo: false)
        state.setFocus(.insert)
        let store = TestStore(initialState: state) { ReviewFeature() }

        await store.press(.h)
        await store.press(.leftArrow)
        await store.press(.j, .control)

        #expect(store.state.focus == .insert)
        #expect(store.state.diff.editor.session != nil)
    }

    // MARK: - The comment layer's gate

    @Test("c opens the layer and closes it again, and only over a pull request", .tags(.reviewComments))
    func theCommentKeyTogglesTheLayer() async {
        let store = TestStore(initialState: pullRequest(reviewing: [changed("a.txt", hunks: 2)])) {
            ReviewFeature()
        }
        store.exhaustivity = .off

        await store.press(settling: .c)
        #expect(store.state.diff.comments != nil)
        // Nothing about focus moved: the layer is not a `Focus` case, and the keyboard goes back to
        // the pane it left.
        #expect(store.state.focus == .diff)

        await store.press(settling: .c)
        #expect(store.state.diff.comments == nil)
    }

    @Test("While the layer is up every other key is silent, the half page included")
    func theLayerSilencesEverythingElse() async {
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 3)])
        state.diff.toggleComments()
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off

        // The keys the layer answers to.
        for key in [KeyInput(.j), KeyInput(.k), KeyInput(.downArrow), KeyInput(.upArrow), KeyInput(.i)] {
            #expect(store.state.handles(key), "\(key.cap) should reach the layer")
        }
        #expect(store.state.handles(KeyInput(.escape)))
        #expect(store.state.handles(KeyInput(.c)))

        // And the ones it silences. The half page is the one that matters: it bypasses the reducer,
        // so a gate anywhere but `dispatch(for:)` would let the pane scroll out from under the
        // popover's anchor row (ADR-008).
        for key in [
            KeyInput(.j, .control),
            KeyInput(.k, .control),
            KeyInput(.downArrow, .control),
            KeyInput(.upArrow, .control),
            KeyInput(.space),
            KeyInput(.return),
            KeyInput(.l),
            KeyInput(.t),
            KeyInput(.o),
            KeyInput(.r),
            KeyInput(.questionMark),
            // Nothing is open to save, so the key that would save one is silent too — and the submit
            // it otherwise means belongs outside this layer (ADR-008).
            KeyInput(.return, [.command])
        ] {
            #expect(store.state.handles(key) == false, "\(key.cap) should be silent while the layer is up")
        }

        await store.press(settling: .j, .control)
        #expect(store.state.diff.scrollTarget == nil)
    }

    @Test(
        "The composer silences every key but the two that leave it, so the rest reach the field",
        arguments: KeyInput.Key.allCases
    )
    func theComposerClaimsOnlyTheKeysThatLeaveIt(key: KeyInput.Key) {
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 2)])
        state.diff.toggleComments()
        state.diff.comments?.openDraft(replying: false, seedingHunk: nil, at: 1)
        #expect(state.diff.comments?.hasDraft == true)

        // A claimed press is one `onKeyPress` reports handled, which is what stops AppKit routing it
        // into the composer's text view: while a draft is open `h`, `i` and `j` are letters being
        // typed, not review keys — ADR-010's rule, one surface along.
        #expect(state.handles(KeyInput(key)) == (key == .escape))
        #expect(state.dispatch(for: KeyInput(.escape)) == .motion(.ascend))
        // The other of the two: ⌘⏎ saves the draft here rather than submitting the review, and the
        // submit meaning is unreachable while there is something to save (ADR-008).
        #expect(state.dispatch(for: KeyInput(.return, [.command])) == .saveRequested)
    }

    @Test("j and k step the layer's cursor rather than the hunks underneath it")
    func theLayerTakesTheMotions() async throws {
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 3)])
        state.writeThreads([
            ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: []),
            ReviewThread(id: "T2", path: "a.txt", anchor: .line(11, side: .new), comments: [])
        ])
        state.diff.toggleComments()
        let store = TestStore(initialState: state) { ReviewFeature() }
        store.exhaustivity = .off
        let highlighted = store.state.diff.highlightedHunkID

        await store.press(settling: .j)

        #expect(store.state.diff.comments?.selection == "T2")
        #expect(store.state.diff.highlightedHunkID == highlighted)
    }

    @Test("Esc leaves the composer and its layer in one press")
    func escapeLeavesTheComposerAndItsLayerAtOnce() async throws {
        let notes = LockIsolated<[Annotation]>([])
        var state = pullRequest(reviewing: [changed("a.txt", hunks: 2)])
        state.writeThreads([ReviewThread(id: "T1", path: "a.txt", anchor: .line(1, side: .new), comments: [])])
        let store = TestStore(initialState: state) {
            ReviewFeature()
        } withDependencies: {
            $0.reviewAdapter = .annotating(notes)
        }
        store.exhaustivity = .off

        await store.press(settling: .c)
        await store.press(settling: .i)
        try #require(store.state.diff.comments?.hasDraft == true)

        await store.press(settling: .escape)
        #expect(store.state.diff.comments == nil)
        // Leaving the draft keeps nothing.
        #expect(notes.value.isEmpty)
        // One ring further out is the pane the layer was over.
        #expect(store.state.focus == .diff)
    }

    // MARK: - Claude Code's proposals

    private typealias Dispatch = ReviewFeature.KeyDispatch

    private func dispatches(_ state: ReviewFeature.State) -> (accept: Dispatch?, reject: Dispatch?, edit: Dispatch?) {
        (
            state.dispatch(for: KeyInput(.return, [.command])),
            state.dispatch(for: KeyInput(.x)),
            state.dispatch(for: KeyInput(.i))
        )
    }

    @Test("Over a proposal to the developer ⌘⏎ accepts it, x rejects it and i edits it", .dependencies(proposalDependencies), .tags(.proposalJudgement))
    func keysOverAProposal() {
        let keys = dispatches(ProposalTests.popover())

        #expect(keys.accept == .proposalAccepted)
        #expect(keys.reject == .proposalRejected)
        #expect(keys.edit == .editStarted)
    }

    @Test("Over a proposal the line no longer fits only x acts, and over a hint only ⌘⏎ does", .dependencies(proposalDependencies), .tags(.reviewerHints))
    func keysOverAStaleProposalAndAHint() {
        let stale = dispatches(ProposalTests.popover(outdated: true))
        let hint = dispatches(ProposalTests.popover(on: ProposalTests.draft(audience: .reviewer)))

        #expect(stale.accept == nil)
        #expect(stale.reject == .proposalRejected)
        #expect(stale.edit == nil)
        #expect(hint.accept == .proposalAccepted)
        #expect(hint.reject == nil)
        #expect(hint.edit == nil)
    }

    @Test("Over a comment a person wrote ⌘⏎ and x stay silent, and i still replies", .dependencies(proposalDependencies), .tags(.proposalJudgement))
    func keysOverAPersonsComment() {
        let person = ReviewThread(id: "PRRT_1", path: ProposalTests.path, anchor: .line(14, side: .new), comments: [
            ReviewThread.Comment(id: "c1", author: "octocat", body: "Why?", createdAt: .distantPast)
        ])
        var state = ProposalTests.loaded(threads: [person])
        state.diff.toggleComments()
        state.diff.comments?.select("PRRT_1")

        let keys = dispatches(state)

        #expect(keys.accept == nil)
        #expect(keys.reject == nil)
        #expect(keys.edit == .editStarted)
    }

    @Test("x is no key outside the popover, and ⌘⏎ is still the verdict there", .dependencies(proposalDependencies), .tags(.proposalJudgement))
    func keysOutsideThePopover() {
        var state = ProposalTests.popover()
        state.diff.comments = nil

        let keys = dispatches(state)

        #expect(keys.reject == nil)
        #expect(keys.accept == .submitStarted)
    }

    @Test("An open composer keeps ⌘⏎ for saving what is typed, and x is a letter in it", .dependencies(proposalDependencies), .tags(.proposalJudgement))
    func keysWithAComposerOpen() {
        var state = ProposalTests.popover()
        state.diff.comments?.openDraft(replying: false, seedingHunk: nil, at: 12)

        let keys = dispatches(state)

        #expect(keys.accept == .saveRequested)
        #expect(keys.reject == nil)
        #expect(keys.edit == nil)
    }

    @Test("A held key judges one proposal, not the next ones as well", .dependencies(proposalDependencies), .tags(.proposalJudgement))
    func judgingDoesNotRepeat() {
        let state = ProposalTests.popover()

        #expect(state.dispatch(for: KeyInput(.return, [.command]), repeated: true) == nil)
        #expect(state.dispatch(for: KeyInput(.x), repeated: true) == nil)
    }

    @Test("While a proposal is on its way to the host nothing judges it again", .dependencies(proposalDependencies), .tags(.proposalJudgement))
    func nothingJudgesWhileSending() {
        var state = ProposalTests.popover()
        let annotation = Annotation(path: ProposalTests.path, target: .newThread(line: 12), text: "Name this.")
        let proposal = state.proposals[0].id
        state.diff.comments?.beginSaving(annotation, proposal: proposal)

        let keys = dispatches(state)

        #expect(keys.accept == nil)
        #expect(keys.reject == nil)
        #expect(keys.edit == nil)
    }

    @Test("A working tree has no popover, so x is unbound there", .dependencies(proposalDependencies), .tags(.proposalJudgement))
    func xIsUnboundOverAWorkingTree() {
        let state = ReviewFeature.State.loaded(.mixedChanges, focus: .diff)

        #expect(state.dispatch(for: KeyInput(.x)) == nil)
    }

    @Test("The bar's row follows the cursor through a proposal, a stale one and a hint", .dependencies(proposalDependencies), .tags(.reviewerHints))
    func theHintContextFollowsTheProposal() {
        #expect(ProposalTests.popover().hintContext == .proposal)
        #expect(ProposalTests.popover(outdated: true).hintContext == .outdatedProposal)
        #expect(ProposalTests.popover(on: ProposalTests.draft(audience: .reviewer)).hintContext == .reviewerHint)

        var composer = ProposalTests.popover()
        composer.diff.comments?.openDraft(replying: false, seedingHunk: nil, at: 12)
        #expect(composer.hintContext == .commentDraft)
    }
}
