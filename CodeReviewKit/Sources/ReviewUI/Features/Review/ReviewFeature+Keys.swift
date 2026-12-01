/// The review's keymap. One table, read twice: by the reducer when a press arrives, and by
/// the view when `onKeyPress` has to answer `.handled` or `.ignored` before any reducer has
/// run. Because both go through `dispatch(for:)`, what the app *does* with a key and what it
/// *claims* about it cannot drift (ADR-008).
extension ReviewFeature {
    /// What a key stands for. Deliberately not `Action`: a key means one thing, and what that
    /// thing does to the state is the reducer's business — which is also why this can be
    /// `Sendable` where `Action` cannot.
    enum KeyDispatch: Equatable, Hashable, Sendable {
        case motion(ReviewMotion)
        case markToggled
        /// The one row named after its key rather than its meaning, because it has no single
        /// one: `Enter` goes inward on the file list and folds a hunk on the diff.
        case returnKeyPressed
        case editStarted
        case todoStarted
        /// The comment layer over the selected file's diff (issue #58). Pull requests only: a working
        /// tree has nowhere to keep a comment.
        case commentsToggled
        /// Keeps what is being typed: the insert buffer written into the file, the composer's draft
        /// sent to the host. `⌘⏎` resolves to this while either surface is open and to
        /// `submitStarted` when neither is — the one key a layer re-means (ADR-008).
        case saveRequested
        /// Between the whole file list and the files not yet viewed (*Walk the changed files*).
        /// Bound over a working tree and a pull request alike: both answer `viewed`.
        case filterToggled
        /// Opens the search field above the file list (*Find a file by name*). Bound over a
        /// working tree and a pull request alike: the query only chooses among files already in
        /// hand.
        case searchStarted
        /// Between the whole pull request and what is new since the reviewer last looked (ADR-005).
        /// A working tree has one answer to both, so the key is inert there.
        case rangeToggled
        /// Puts the verdict overlay up (*Comment on a pull request*). Gated by
        /// `review.availableVerdicts` rather than by mode directly — a working tree offers its own
        /// narrower set, one verdict rather than three (ADR-005, ADR-009).
        case submitStarted
        /// The `?` overlay, which is a layer over the review rather than a pane in it (ADR-008).
        case helpToggled
        /// The one key that leaves the review: Xcode over a working tree, the pull request's own
        /// diff in the browser over one.
        case openRequested
        /// The one dispatch the reducer cannot carry out: half a page moves the rendered pane,
        /// which is the view's state and not the review's (ADR-008).
        case scroll(DiffScroll.Direction)
        /// `Esc`, and only while the guided tour's welcome card is up — the one key that card
        /// answers to. Its own case rather than `.motion(.ascend)`: the card closes, it does not
        /// unwind a ring.
        case tourDismissed
        /// `⌘⏎` over a proposal or a hint of Claude Code's in the comments popover: post it, or tick it off. Not a
        /// keymap row: `submitStarted` resolves to it, as it does to `saveRequested`.
        case proposalAccepted
        /// `x` over a proposal to the developer: turn it down. Bound only while the popover's cursor
        /// is on one.
        case proposalRejected
    }

    /// Modifiers are part of the key, so a combination this table does not name is simply not
    /// bound: ⌘-anything stays unhandled and reaches the menu bar.
    static let keymap: [KeyInput: KeyDispatch] = [
        KeyInput(.j): .motion(.next),
        KeyInput(.downArrow): .motion(.next),
        KeyInput(.k): .motion(.previous),
        KeyInput(.upArrow): .motion(.previous),
        KeyInput(.l): .motion(.descend),
        KeyInput(.rightArrow): .motion(.descend),
        KeyInput(.h): .motion(.ascend),
        KeyInput(.leftArrow): .motion(.ascend),
        KeyInput(.escape): .motion(.ascend),
        // What `Enter` means is dispatched by focus in the reducer.
        KeyInput(.return): .returnKeyPressed,
        KeyInput(.space): .markToggled,
        // Commands, not motions: a navigation key a reviewer mashes must never be able to
        // start typing into their repository (ADR-010).
        KeyInput(.i): .editStarted,
        KeyInput(.t): .todoStarted,
        // `f` is a letter like `i` and `t`, and bound in both kinds of review: a working tree and a
        // pull request both answer whether a file is viewed.
        KeyInput(.f): .filterToggled,
        // `/` is a letter-like key in the same family as `f`, and bound in both kinds of review.
        KeyInput(.slash): .searchStarted,
        // `r` is a letter like `i` and `t`, and inert in a working tree — `dispatch(for:)` is where
        // that is decided, not the view (ADR-008).
        KeyInput(.r): .rangeToggled,
        // ⌘⏎ is deliberately a modified `Enter`: neither saving what is being typed nor submitting a
        // review is something a reviewer may do by leaning on the key that folds a hunk. Which of the
        // two it means is `dispatch(for:)`'s answer, because it turns on what is open (ADR-008).
        KeyInput(.return, [.command]): .submitStarted,
        // The comment layer, pull-request-only: a working tree has nowhere to keep a comment.
        KeyInput(.c): .commentsToggled,
        // Live only in that layer, over a proposal of Claude Code's; `dispatch(for:)` is where that is
        // decided, and no menu item carries `x` (ADR-008).
        KeyInput(.x): .proposalRejected,
        // Bound in both modes, unlike `c` and `r`: every review has something to open.
        KeyInput(.o): .openRequested,
        // Shift is not part of a key, so the row is `?` and not `⇧/`: the cap a reviewer
        // presses is what the table names (ADR-008).
        KeyInput(.questionMark): .helpToggled,
        // The half page is the navigation pair under Control — one key for stepping a hunk and
        // one for scrolling past it, rather than a second mnemonic to learn (ADR-008).
        // Control is part of the key, so bare `j`/`k` and the arrows keep their own meaning.
        KeyInput(.j, .control): .scroll(.down),
        KeyInput(.downArrow, .control): .scroll(.down),
        KeyInput(.k, .control): .scroll(.up),
        KeyInput(.upArrow, .control): .scroll(.up)
    ]
}

extension ReviewFeature.KeyDispatch {
    /// Whether holding the key means asking again — an answer the *row* owns rather than the key
    /// (ADR-008), because the reason to narrow it is a meaning: a toggle held down would flicker
    /// the overlay open and shut, and a held `Esc` would unwind two layers of the onion in one
    /// press.
    var repeats: Bool {
        switch self {
        // A held range toggle would flicker the diff between two questions, and a submit is a
        // deliberate act — the repeat rule's logic both times (ADR-008).
        // A held `c` would flicker the popover open and shut, and a held save would write the same
        // words a second time — the same logic.
        // A held `f` would flicker the file list between two shapes, for the same reason.
        // A held `/` would re-open the search layer on every auto-repeat.
        case .motion(.ascend), .helpToggled, .rangeToggled, .submitStarted, .filterToggled, .searchStarted: false

        // A held `o` would relaunch Xcode or the browser on every auto-repeat.
        case .commentsToggled, .saveRequested, .openRequested: false

        // A held key would judge one proposal after another.
        case .proposalAccepted, .proposalRejected: false
        default: true
        }
    }

    /// Which keys still mean something over a line cursor (*Stage line by line*): the motions, the
    /// mark, the overlay, the scroll and the two that open a session — `i` and `t` read the cursor
    /// as the line to open at rather than being about the hunk alone (ADR-010). Only `Enter` waits
    /// one ring further out: a fold is a hunk's, and the layer is inside one. The pull-request
    /// pair addresses the whole review rather than anything under the cursor, so it stays live — and
    /// a composer opened from here leaves `focus` on the line layer, so the key that saves it has to
    /// be live here too.
    var livesInLineLayer: Bool {
        switch self {
        case .motion, .markToggled, .helpToggled, .scroll, .rangeToggled, .submitStarted, .filterToggled: true
        case .searchStarted: true
        case .editStarted, .todoStarted, .commentsToggled, .saveRequested, .openRequested: true
        case .proposalAccepted, .proposalRejected: true
        case .returnKeyPressed: false

        // Unreachable in practice: `dispatch(for:)` answers `.tourDismissed` only while the
        // welcome card is up, and that precedes the review ever reaching the line layer.
        case .tourDismissed: false
        }
    }

    /// What the comment layer answers to (issue #58): the motions that step its cursor and close it,
    /// the `i` that answers the remark under it, and `c` itself. Everything else is silent while it
    /// is up — including the half page, which is the point: the row the popover hangs on lives in a
    /// `LazyVStack`, and a recycled lazy row takes the popover's anchor with it.
    /// A composer inside the layer narrows this further; that is `dispatch(for:)`'s own line.
    var actsOnCommentLayer: Bool {
        switch self {
        case .motion(.next), .motion(.previous), .motion(.ascend): true
        case .editStarted, .commentsToggled, .proposalAccepted, .proposalRejected: true
        default: false
        }
    }

    /// What the pull request's card answers to: the two motions that step its description and the
    /// `ascend` that takes it off. Everything else is silent while it is up — the `?` overlay's
    /// rule, over a card that binds no key of its own (ADR-008).
    var actsOnInfoCard: Bool {
        switch self {
        case .motion(.next), .motion(.previous), .motion(.ascend): true
        default: false
        }
    }

    /// The overlay is the outermost layer of the unwind order, and these are the two keys
    /// that take it off again (ADR-008).
    var closesHelp: Bool {
        switch self {
        case .motion(.ascend), .helpToggled: true
        default: false
        }
    }

    /// Only a pull request has a range to flip and somewhere to keep a comment. A working tree has
    /// neither, so over one these keys are not bound at all (*Local repositories and pull requests*).
    /// `submitStarted` is deliberately absent: it is gated by `review.availableVerdicts`, not by
    /// mode, so a working tree's own narrower set gates it the same way, not this list (ADR-005,
    /// ADR-009). `saveRequested` is absent for its own reason: insert mode is the working tree's
    /// own surface, and ⌘⏎ is what writes its buffer (ADR-010).
    var isPullRequestOnly: Bool {
        switch self {
        case .rangeToggled, .commentsToggled: true
        default: false
        }
    }

    /// What the verdict overlay answers to: the two motions that step the choice, the `Enter` that
    /// confirms it and the `ascend` that cancels. Everything else is silent while it is up — the
    /// shortcuts layer's rule, one layer further in (ADR-008).
    var actsOnSubmitPrompt: Bool {
        switch self {
        case .motion(.next), .motion(.previous), .motion(.ascend), .returnKeyPressed: true
        default: false
        }
    }
}

extension ReviewFeature.State {
    /// What this press does right now, or `nil` when the review does not answer to it.
    /// `repeated` is the keyboard asking again while the key is held — the one thing about a
    /// press that is not part of the `KeyInput` identifying it.
    func dispatch(for input: KeyInput, repeated: Bool = false) -> ReviewFeature.KeyDispatch? {
        // Ahead of every other branch: the welcome card silences the whole review but the one key
        // that closes it (only the tour's own layer works this way — every other layer narrows
        // the table below rather than pre-empting it, because only this one precedes a review the
        // reviewer has not started driving yet).
        if welcomeTourStep != nil {
            return input == KeyInput(.escape) ? .tourDismissed : nil
        }
        guard var dispatch = ReviewFeature.keymap[input] else { return nil }
        // ⌘⏎ confirms the verdict overlay while one is up, saves the text surface that is open, and
        // opens the overlay when neither is: one row, three meanings, resolved here because a layer
        // is what decides between them (ADR-008). The overlay answers first, and its own box is why
        // — ⌘⏎ inside it submits the review, not a comment there is no child to keep.
        if dispatch == .submitStarted, submit != nil {
            dispatch = .returnKeyPressed
        } else if dispatch == .submitStarted, hasHandedOverKeyboard {
            dispatch = .saveRequested
        } else if dispatch == .submitStarted, diff.comments?.canJudgeWithReturn == true {
            dispatch = .proposalAccepted
        }
        // Claude Code's proposals are judged only from the popover, with the cursor on one: `x` is
        // not a key anywhere else, and `i` there is a reply only to a comment a person wrote.
        if dispatch == .proposalRejected, diff.comments?.canReject != true {
            return nil
        }
        if dispatch == .editStarted, let comments = diff.comments, comments.selectedProposal != nil,
           !comments.hasDraft, !comments.canEdit {
            return nil
        }
        // The two keys that leave a text surface of the review's own, named by cap rather than by
        // dispatch: `h` and `←` are `ascend` too, and while typing they move the caret (ADR-010).
        let leavesTheTyping = input == KeyInput(.escape) || input == KeyInput(.return, [.command])
        // Every other review key is inert while typing, so the keystroke travels on into the text
        // view (ADR-010).
        guard focus != .insert || leavesTheTyping else { return nil }
        // The field is a text surface of the review's own: while it holds the keyboard every other
        // key is a character being typed, so only the two that leave it stay live (ADR-010).
        let leavesTheSearch = input == KeyInput(.escape) || input == KeyInput(.return)
        guard !fileTree.isSearching || leavesTheSearch else { return nil }
        // The read `i`/`t` spent opening the session is a layer of its own, if a brief one:
        // only `ascend` reaches it, to cancel a request nothing has appeared for yet (ADR-010).
        guard !diff.editor.isOpeningSession || dispatch == .motion(.ascend) else { return nil }
        // The comment layer takes the keys it answers to and silences the rest — the line layer's
        // keys included, and the half-page pair above all, which is why the gate is here and not in
        // the view: the half page deliberately bypasses the reducer (ADR-008).
        // A composer inside it narrows that to the same two keys as a session: a claimed press is
        // reported handled, and AppKit then never routes it to the field the caret is in (ADR-010).
        if let comments = diff.comments {
            guard comments.hasDraft ? leavesTheTyping : dispatch.actsOnCommentLayer else { return nil }
        }
        // The line layer keeps its own keys and silences the hunk-level ones (*Stage line by line*).
        guard focus != .lines || dispatch.livesInLineLayer else { return nil }
        // A working tree has no range to flip and nowhere to keep a comment, so those keys are
        // simply not bound over one. Here rather than in the view for ADR-008's reason: a gate
        // the half page could bypass is not a gate.
        guard isPullRequest || !dispatch.isPullRequestOnly else { return nil }
        // `⌘⏎` opens the overlay only where the review has a verdict to offer — a working tree
        // offers `.approve` alone (ADR-009), so the gate reads the review's own capability rather
        // than assuming "pull request only".
        guard dispatch != .submitStarted || !review.availableVerdicts.isEmpty else { return nil }
        // The verdict overlay is a layer of its own, and the innermost one of the three: while it
        // is up it takes the four keys it answers to and silences the rest — the `?` overlay's
        // rule, above the `?` overlay's own guard because it opens over the review, not over the
        // shortcuts (ADR-008). A box inside it narrows the layer to the same two keys a composer
        // does: everything else is a letter being typed (ADR-010).
        if let submit {
            guard submit.isWritingComment ? leavesTheTyping : dispatch.actsOnSubmitPrompt else {
                return nil
            }
        }
        // The card the badge opens is the next layer out — the order `ReviewView` stacks them in — and
        // it takes the three keys it answers to and silences the rest, the half page above all,
        // which deliberately bypasses the reducer (ADR-008).
        guard !isInfoVisible || dispatch.actsOnInfoCard else { return nil }
        // While the shortcuts are up the review moves nowhere. The guard sits here rather
        // than in `apply(_ motion:)` because that one gates only motions, and the half page
        // deliberately bypasses the reducer — the bar would have claimed `esc` was the one
        // live key while the diff scrolled behind the backdrop.
        guard !isHelpVisible || dispatch.closesHelp else { return nil }
        guard !repeated || dispatch.repeats else { return nil }
        return dispatch
    }

    /// The one question the view asks of the keymap, and the only key logic left in it:
    /// `onKeyPress` must decide whether to swallow the press synchronously, and a key this
    /// review does not answer to has to travel on — to the text view, or to the menu bar.
    func handles(_ input: KeyInput, repeated: Bool = false) -> Bool {
        dispatch(for: input, repeated: repeated) != nil
    }
}
