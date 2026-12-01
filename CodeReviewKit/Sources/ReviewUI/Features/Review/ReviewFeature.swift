import ComposableArchitecture
import Foundation
import Models

/// The subscription to the repository is started by whoever installs the state —
/// `AppFeature` installing what `LaunchFeature` delegates, `PreviewCatalog` for a preview —
/// never by the view appearing. A SwiftUI `.task` only re-runs when view *identity* changes,
/// which is not the same thing as the repository changing, and the difference is invisible to
/// a `TestStore`.
///
/// The coordinator of six features: `fileTree`, `diff` and `marking` are always
/// present, `submit` is up only while the verdict overlay is. `focus`, the keymap surface
/// (`ReviewFeature+Keys.swift`) and the diff itself — `files` and `selectedFileID`, which the
/// funnels below push into every child — stay here; everything else moved to the child that
/// owns it.
@Reducer
public struct ReviewFeature {
    /// Which layer the keyboard is driving. `insert` is the third, innermost one, which
    /// is why `ascend` unwinds one layer rather than jumping to the file list.
    public enum Focus: Equatable, Hashable, Sendable {
        case fileList
        case diff
        /// The line layer under a hunk (*Stage line by line*): a line cursor, an explicit selection, and
        /// only the keys that mean something over them.
        case lines
        /// Typing goes into the edit buffer; every review key is inert (ADR-010).
        case insert
    }

    /// Which end of the new file the highlight lands on: `j` out of a file continues at
    /// the top of the next one, `k` at the bottom of the previous one (ADR-003).
    public enum Landing: Equatable, Sendable {
        case firstHunk
        case lastHunk
    }

    @ObservableState
    public struct State: Equatable {
        public let review: ReviewRef
        /// What names this review wherever the window needs a label — the panel folder's last
        /// component for a working tree, the pull request's `owner/repo #123` for one. Provided at
        /// open time rather than derived here: a `GrantID` carries nothing path-like to derive it
        /// from (ADR-005).
        public let displayName: String
        /// One size for the whole review, not one per hunk.
        public private(set) var context: DiffContext
        /// How much of the changes the review asks for. A working tree can only answer `.all`, so
        /// this only ever moves in pull-request mode.
        public private(set) var range: DiffRange = .all
        /// Whether the review is of a pull request rather than a working tree. Derived from the
        /// ref's own case, never from a URL sniff (ADR-005).
        public var isPullRequest: Bool { review.isPullRequest }
        /// The chosen size outlives the review it was chosen in — one size for every
        /// repository, absent until the reviewer changes it.
        @Shared(.appStorage("diffContextLines")) var storedContextLines: Int?
        /// Settings ▸ Navigation ▸ Move on after marking. On by default: marking steps to the
        /// next hunk, exactly as `j` would, unless the reviewer turns it off.
        @Shared(.appStorage(SettingsFeature.moveOnAfterMarkingKey)) var movesOnAfterMarking = true
        /// The diff and the file it is being read at. Plain values pushed into the children by
        /// the two funnels below, never a reference they all point at: this feature is their one
        /// writer, and a state that aliases its own copies is no longer a value.
        public private(set) var files: [ChangedFile] = []
        public private(set) var selectedFileID: ChangedFile.ID?
        /// The comments already on the changes, pushed into the children by `writeThreads` — the diff draws them and
        /// the tree counts them, and neither can see the other's copy: the host's plus the open proposals.
        public private(set) var threads: [ReviewThread] = []
        /// What the host sent: the threads that are not Claude Code's proposals.
        public var hostThreads: [ReviewThread] { threads.filter { $0.comments.first?.proposal == nil } }
        /// Claude Code's proposals on every pull request whose review is not submitted, by address.
        @Shared(.proposals) var proposalStore: [String: [StoredProposal]] = [:]
        /// The proposals whose words are on their way to the host. Shared across windows, so neither a reopened
        /// popover nor a second window on the same pull request posts one twice.
        @Shared(.postingProposals) var postingProposals: Set<String> = []
        /// Genuinely shared, unlike the two above: `MarkingFeature` writes it and its two
        /// siblings read it.
        @Shared(value: []) var marksInFlight: Set<String>

        public var fileTree: FileTreeFeature.State
        public var diff: DiffFeature.State
        var marking: MarkingFeature.State
        /// The verdict overlay, absent until `⌘⏎` opens it. A layer over the review, like
        /// the shortcuts and for the same reasons (ADR-008).
        public internal(set) var submit: SubmitReviewFeature.State?

        /// `focus == .insert ⟺ diff.editor.session != nil` — held by the mutating helpers,
        /// not by the compiler: previews and tests assign `focus` directly.
        public var focus: Focus = .fileList
        /// Not a `Focus` case: focus answers which pane the keyboard is driving, and while
        /// the shortcuts are up it is driving none of them (ADR-008).
        public var isHelpVisible = false
        /// What `TipGroup(.ordered)` says is next, reported by the view the way a key press is.
        /// Whether its anchor is actually on screen right now is `tourAnchor`'s to resolve.
        public var tourStep: TourStep?
        /// What the pull request says about itself, absent over a working tree and until the first
        /// read has answered (ADR-005).
        public private(set) var pullRequest: PullRequestFacts?
        /// Whether the card was asked for — a layer over the review, exactly as the shortcuts
        /// are, and not a `Focus` case for the same reason.
        public var isInfoOpen = false
        /// How far the reviewer has stepped the card's description. A count and not an offset:
        /// where a rendered view is scrolled to is the view's own state (ADR-008).
        public private(set) var infoScrollSteps = 0
        public var isLoading = false
        public private(set) var hasLoaded = false
        /// A re-read the reviewer asked for — ⌘R, or the one a submitted verdict triggers — is in
        /// flight. Separate from `isLoading`, which replaces the content and must not (ADR-006).
        public var isAskingAgain = false
        /// Shown *beside* the content once something has loaded, never instead of it: git
        /// is unreadable for short stretches by design (ADR-006).
        public var loadFailure: String?
        /// One ask per stretch of refusals: a pull request re-reads every 15 s, so without this a
        /// cancelled prompt would come back a quarter of a minute later, forever (ADR-012).
        var hasReportedRefusedCredential = false
        /// What the *list* has to admit about itself — a withheld remainder, a baseline that is
        /// gone. Absent for a working tree, which is read whole every time (see `ChangeSet`).
        public private(set) var notice: ChangeSet.Notice?
        /// The path the reviewer clicked out of the diff band, held for as long as the band
        /// confirms it.
        var copiedPath: String?
        /// The extensions the lexer offer has already been made for, asked or dismissed. Outlives
        /// the review and every window: the offer is about the app, not about this diff.
        @Shared(.askedExtensions) public var askedExtensions: [String] = []
        /// How many times File ▸ Choose Xcode Project… has asked for the panel. A count and not a
        /// flag, for `LaunchFeature.repositoryPanelRequests`' reason: asking is the reducer's and
        /// running the panel is the shell's (ADR-011).
        public var xcodeProjectPanelRequests = 0

        public init(
            review: ReviewRef,
            displayName: String,
            xcodeProject: URL? = nil,
            context: DiffContext = .default
        ) {
            self.review = review
            self.displayName = displayName
            self.xcodeProject = xcodeProject
            self.context = context
            // Reads `_marksInFlight`, the property wrapper's own backing storage, rather than
            // `$marksInFlight`: the tracked getters `@ObservableState` generates read `self` in a
            // way the definite initializer rejects before every stored property — `fileTree`,
            // `diff` and `marking` among them — has a value.
            _fileTree = FileTreeFeature.State(marksInFlight: _marksInFlight)
            _diff = DiffFeature.State(
                marksInFlight: _marksInFlight,
                review: review
            )
            _marking = MarkingFeature.State(review: review, marksInFlight: _marksInFlight)
            // `focus` defaults to `.fileList`, but the two panes' own mirror of it does not:
            // without this, a fresh review renders the file list's cursor as unfocused until
            // something else calls `setFocus`.
            setFocus(.fileList)
        }

        /// Edit ▸ Undo's enablement — the App target cannot see the editor's own fields. False
        /// while the verdict overlay is up: ⌘Z is a menu equivalent, and a menu equivalent fires
        /// ahead of the responder chain — the one key that bypasses `dispatch(for:)` (ADR-008).
        public var canUndoLastEdit: Bool { diff.editor.canUndoLastEdit && submit == nil }

        /// A session outranks an emptied diff: the editor must survive an update that
        /// removed the last change (ADR-010's session-first rule).
        public var hasNothingToReview: Bool { files.isEmpty && diff.editor.session == nil }

        /// Whether a read the reviewer is waiting on is in flight: the first one, or one they asked
        /// for. The fifteen-second poll is deliberately not one — a spinner blinking on its own would
        /// say the app was busy when nobody asked.
        public var isAskingForFacts: Bool { isLoading || isAskingAgain }

        /// One authority for the three ways in — the `?` row, the Help menu item and the bar's
        /// own chip — so a path cannot come to mean something the others do not (ADR-008).
        mutating func toggleHelp() {
            isHelpVisible.toggle()
        }

        /// The two ways the card moves — the toolbar badge and the `Esc` that takes it off — through one
        /// authority, so neither route can come to mean something the other does not (ADR-008).
        mutating func toggleInfo() {
            isInfoOpen.toggle()
        }

        /// The reviewer has answered the lexer offer for this extension, by asking or by
        /// declining, and it is never raised again.
        mutating func settleLanguageRequest(for fileExtension: String) {
            guard !askedExtensions.contains(fileExtension) else { return }
            $askedExtensions.withLock { $0.append(fileExtension) }
        }

        /// One step of the card's description, in whichever direction. Never below zero: the card
        /// spends this as a delta, and a count run negative would owe presses back.
        mutating func stepInfoScroll(by steps: Int) {
            infoScrollSteps = max(0, infoScrollSteps + steps)
        }

        /// The one funnel for the diff: hands the new files to every child and rebuilds the tree's
        /// caches. Deliberately does not reclamp — the callers that may do.
        mutating func writeFiles(_ files: [ChangedFile]) {
            self.files = files
            fileTree.setFiles(files)
            diff.setFiles(files)
            marking.setFiles(files)
            fileTree.rebuild()
        }

        /// The one funnel for the comments: hands them to both children that render them (issue #58).
        /// Deliberately does not reclamp, and deliberately not `@Shared` — a child holding a reader
        /// over this feature's box would stop it being a value.
        mutating func writeThreads(_ threads: [ReviewThread]) {
            self.threads = threads
            diff.setThreads(threads)
            fileTree.setThreads(threads)
        }

        /// The one way the selection changes, so the highlight can never be left on the
        /// file the reviewer left (ADR-003). Re-selecting the same file is a non-event: it
        /// must not throw away the hunk they had reached.
        mutating func selectFile(_ id: ChangedFile.ID?, landingOn landing: Landing = .firstHunk) {
            // The layer is a place *in* a file: any selection gesture leaves it — even a
            // click on the file already selected, which arrives here with the focus moved
            // and would otherwise strand the session behind the early return.
            diff.lineMode = nil
            // Both layers are places *in* a file, so any selection gesture leaves them — the draft
            // in the comment layer included.
            diff.comments = nil
            if focus == .lines {
                setFocus(.diff)
            }
            guard id != selectedFileID else { return }
            // A refused write's banner belongs to the place it happened.
            diff.editor.selectionWillChange()
            marking.selectionWillChange(landingOn: id)
            diff.selectionWillChange()
            selectedFileID = id
            fileTree.setSelectedFileID(id)
            diff.setSelectedFileID(id)
            diff.land(on: landing)
        }

        /// Puts the comment layer back where a refused comment belongs, so its words have a composer
        /// to return to. Silent where the file has left the change set since: there is no
        /// diff left to anchor in.
        mutating func reopenComments(for annotation: Annotation) {
            guard files.contains(where: { $0.id == annotation.path }) else { return }
            // Only where it moves: re-selecting the file the reviewer never left would close the
            // line layer under them (ADR-008).
            if annotation.path != selectedFileID {
                selectFile(annotation.path)
            }
            var replyTarget: ReviewThread.ID?
            if case let .reply(threadID) = annotation.target {
                replyTarget = threadID
            }
            diff.openComments(selecting: replyTarget)
        }

        /// What the shell's panel opens beside: the named project, else the repository — resolved
        /// once, at install time, by `AppFeature` asking `WorkingTreeGrants` for it.
        /// `nil` for a pull request, whose menu command never reaches this
        /// (`AppFeature.canChooseXcodeProject`).
        public private(set) var xcodeProject: URL?

        /// The panel's answer, held until the reducer's `nameTarget` write lands — optimistic, the
        /// same way a mark's checkbox is, so the menu's next press reads the choice that was just
        /// made rather than the one before it.
        mutating func chooseXcodeProject(_ project: URL) {
            xcodeProject = project
        }

        /// Writes `focus` and mirrors it into the two panes that read it as a plain `Bool`,
        /// so neither child can see a layer that is none of its business.
        mutating func setFocus(_ focus: Focus) {
            self.focus = focus
            fileTree.isFocused = focus == .fileList
            diff.isFocused = focus == .diff
            syncTourAnchor()
        }

        /// Mirrors the tour's anchor into the panes that resolve it per row, the same shape
        /// `setFocus` mirrors `focus` in — called again wherever `tourStep` itself changes.
        mutating func syncTourAnchor() {
            fileTree.tourStep = tourAnchor == .fileMode ? .fileMode : nil
            diff.tourStep = tourAnchor == .hunkMode || tourAnchor == .lineMode ? tourAnchor : nil
        }

        mutating func apply(_ changes: ChangeSet) {
            let previousOrder = fileTree.fileOrder
            hasLoaded = true
            // This *is* the diff the write produced, so the gate a settling edit holds opens
            // here rather than when the seam answered (ADR-010).
            diff.editor.settleOnRead()
            // Replaced rather than merged: the notice describes the answer that just arrived, so
            // an answer without one has to take the last one off the screen.
            notice = changes.notice
            // Replaced for the notice's reason: these describe the answer that just arrived, so an
            // answer without them takes the last ones off the card.
            pullRequest = changes.pullRequest
            // A card with nothing left behind it goes, and stays gone: an ask left standing would
            // put it back up unbidden on the next read that answers (ADR-006).
            if pullRequest == nil {
                isInfoOpen = false
            }
            writeFiles(changes.files)
            // After the files: an open layer is revalidated against the new threads, and it is the
            // diff it hangs in that has to be current first. Absent is not empty.
            refreshThreads(host: changes.threads)

            // The session pins selection and highlight to its file and hunk, even one the
            // update removed; the byte precondition resolves the rest at commit (ADR-010).
            if diff.editor.session != nil { return }

            // The layer's session survives an update that kept its hunk — the cursor
            // clamped to a change line that still exists — and closes with it.
            diff.revalidateLineMode()
            if focus == .lines, diff.lineMode == nil {
                setFocus(.diff)
            }

            let anchor = diff.takeHighlightAnchor()
            let survives = { (id: ChangedFile.ID) in changes.files.contains { $0.id == id } }
            if let selectedFileID, survives(selectedFileID) {
                // The file being read is still here, so only a vanished hunk needs correcting.
                if let anchor {
                    diff.highlight(atLine: anchor)
                }
                diff.reclamp()
                return
            }
            selectFile(
                selectedFileID
                    .flatMap { FileTreeFeature.neighbour(of: $0, in: previousOrder, surviving: survives) }
                    ?? fileTree.fileOrder.first
            )
        }

        /// Steps the global context, and remembers the highlighted hunk by line so the
        /// re-read at the new size can find it again (ADR-003). `false` when the
        /// ladder is already at that end: there is nothing to ask git for.
        @discardableResult
        mutating func stepContext(_ change: DiffContext.Change) -> Bool {
            let stepped = context.stepped(change)
            guard stepped != context else { return false }
            context = stepped
            $storedContextLines.withLock { $0 = stepped.lines }
            diff.anchorHighlightToCurrentHunk()
            return true
        }

        /// Flips which changes the review asks for, and remembers the highlighted hunk by line for
        /// the answer that comes back (ADR-005). A range flip merges and splits hunks
        /// wholesale, which is exactly what a positional id cannot survive (ADR-003).
        mutating func toggleRange() {
            range = range == .all ? .sinceLastReview : .all
            diff.anchorHighlightToCurrentHunk()
        }

        /// `Space` is a command rather than a motion: it moves nothing, and what it applies to
        /// follows the focused pane (ADR-008). It resolves the *intent* only — a mark is a
        /// write into the index now, so nothing flips until the seam says it landed (ADR-009).
        func markIntent() -> (target: MarkTarget, viewed: Bool)? {
            switch focus {
            case .fileList:
                return fileMarkIntent()

            case .diff:
                // Whenever an atom is under the cursor, `Space` marks *that* atom — even on a
                // fully viewed file, whose banners are still the working surface.
                guard let file = diff.selectedFile,
                      let location = diff.highlightedLocation,
                      let hunk = diff.selectedHunks.first(where: { $0.id == location.hunk })
                else { return fileMarkIntent() }
                if let run = location.run {
                    guard hunk.changeRuns.indices.contains(run) else { return nil }
                    return (.run(file, hunk, run), !hunk.isRunViewed(run))
                }
                return (.hunk(file, hunk), !hunk.isViewed)

            case .lines:
                // `Space` toggles the line under the cursor — staged out, unstaged in
                // (ADR-009).
                guard let lineMode = diff.lineMode,
                      let file = diff.selectedFile,
                      let hunk = diff.selectedHunks.first(where: { $0.id == lineMode.hunkID }),
                      hunk.changeLineIDs.contains(lineMode.cursor)
                else { return nil }
                return (.lines(file, hunk, [lineMode.cursor]), !hunk.viewedLines.contains(lineMode.cursor))

            case .insert:
                // Every review key is inert while typing (ADR-010).
                return nil
            }
        }

        private func fileMarkIntent() -> (target: MarkTarget, viewed: Bool)? {
            guard let selectedFileID, let file = files.first(where: { $0.id == selectedFileID }) else {
                return nil
            }
            return (.file(file), !file.isViewed)
        }

        /// The write landed: the diff settles and `files` is written in one synchronous pass,
        /// never across two actions, to avoid the flicker between them.
        /// A file that has left the diff since the press leaves everything alone.
        mutating func applyMark(_ target: MarkTarget, viewed: Bool) {
            guard let index = files.firstIndex(where: { $0.id == target.path }) else { return }
            // Looked up fresh, as develop did, rather than trusting the hunk `MarkTarget` captured
            // at `Space`: a reshape between the press and the seam's answer must not resolve
            // stickiness from a snapshot that no longer exists.
            let wasSplit: Bool
            if case let .lines(_, hunk, _) = target,
               let liveHunk = files[index].hunks.first(where: { $0.id == hunk.id }) {
                wasSplit = diff.isSplit(liveHunk, in: files[index])
            } else {
                wasSplit = false
            }
            var files = files
            switch target {
            case let .hunk(_, hunk):
                files[index].setViewed(viewed, ofHunk: hunk.id)

            case let .run(_, hunk, run):
                files[index].setViewed(viewed, ofRun: run, inHunk: hunk.id)

            case let .lines(_, hunk, ids):
                files[index].setViewed(viewed, ofLines: ids, inHunk: hunk.id)

            case .file:
                files[index].setViewed(viewed)
            }
            let disagrees: Bool
            if case let .lines(_, hunk, _) = target {
                disagrees = files[index].hunks.first { $0.id == hunk.id }
                    .map { $0.viewedRuns.contains(true) && $0.viewedRuns.contains(false) } ?? false
            } else {
                disagrees = false
            }
            diff.settle(target, viewed: viewed, wasSplit: wasSplit, disagrees: disagrees)
            // Before the write, which is what rebuilds: set after it, the row would be gone for a
            // frame. An unmark needs no exemption — the file it un-ticked is unviewed either way.
            if files[index].isViewed {
                fileTree.noteMarkedViewed(target.path)
            }
            writeFiles(files)
        }
    }

    public enum Action {
        case onTask
        /// ⌘R over this review: ask the host again, now, and say so. Separate from `onTask`, which a
        /// window activation also sends — only one of the two is a wait the reviewer is in.
        case refreshRequested
        case changedFilesResponse(Result<ChangeSet, any Error>)
        case fileTree(FileTreeFeature.Action)
        case diff(DiffFeature.Action)
        case marking(MarkingFeature.Action)
        case submit(SubmitReviewFeature.Action)
        /// The whole keyboard, as one action — the only way a key reaches this reducer. What
        /// the press means is `dispatch(for:)`'s answer, never the sender's (ADR-008).
        case keyPressed(KeyInput)
        /// Not a key: the context size is stepped by the diff band's buttons, and it applies
        /// to the whole review rather than to the focused pane.
        case context(DiffContext.Change)
        /// The two pointer paths to the overlay the `?` key toggles.
        case helpToggled
        /// Reported by the view when `TipGroup.currentTip` moves on — the same shape as
        /// `keyPressed`, and for the same reason: the group's cursor is the view's to observe and
        /// the step's meaning is the reducer's.
        case tourStepChanged(TourStep?)
        /// The toolbar's state badge, which is the only way the card opens: it binds no key at all
        /// (ADR-008), and `Esc` is what closes it again.
        case infoToggled
        /// The info card's address, clicked. Its own target rather than `openRequested`'s: that
        /// key opens the file-anchored diff, this opens the pull request's own page.
        case pullRequestOpenRequested
        /// Edit ▸ Undo in normal mode — the App target's own path, still gated by focus here
        /// before it reaches the editor (ADR-010).
        case undoRequested
        /// A third pointer path, alongside a file click and `?`: the diff band's path was
        /// clicked. It carries the string that went onto the pasteboard, so what the band
        /// confirms is what was copied rather than a path re-derived here.
        case pathCopied(String)
        /// The lexer offer's button: compose the mail asking for that extension. It carries the
        /// extension the card showed, so the mail is about what was read rather than about
        /// whichever file the selection has moved to since.
        case languageRequested(String)
        /// The same card declined. Settles the extension exactly as asking for it does — the
        /// reviewer has answered either way.
        case languageRequestDismissed(String)
        /// The confirmation's own expiry, so nothing else has to take it down.
        case copyConfirmationFaded
        /// File ▸ Choose Xcode Project…, which only asks: running the panel is the shell's, as
        /// ⌘O's is (ADR-011).
        case xcodeProjectRequested
        /// What that panel answered — the project `o` opens this repository's files in, or the
        /// repository itself to go back to the default.
        case xcodeProjectChosen(URL)
        /// The seam's answer to a committed draft. It rides here rather than inside the comment
        /// layer because the layer holds no repository to check a late answer against (issue #58).
        case commentSaved(Result<Void, any Error>, Annotation, review: ReviewRef)
        /// The same answer for words that began as a proposal, which the host having them takes out of
        /// the store.
        case proposalPosted(Result<Void, any Error>, Annotation, proposal: String, review: ReviewRef)
        /// A tool call from Claude Code, routed here because this window shows the review.
        case mcpRequested(MCPRequest)
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            /// The stored token was refused for this pull request, so the door can ask for
            /// another one (ADR-012).
            case credentialRefused(pullRequest: URL)
            /// The reviewer stepped out of the outermost ring, so the review is over as far as this
            /// feature is concerned: the parent nils its state and the window falls back to the chooser.
            case leftForChooser
        }
    }

    @Dependency(\.pasteboard) var pasteboard
    @Dependency(\.reviewAdapter) var reviewAdapter
    @Dependency(\.continuousClock) var clock
    @Dependency(\.webBrowser) var webBrowser
    @Dependency(\.workingTreeGrants) var workingTreeGrants
    @Dependency(\.guidedTour) var guidedTour
    @Dependency(\.uuid) var uuid
    @Dependency(\.date) var date

    /// Long enough to be read as an answer to the click, short enough never to become chrome.
    private static let copyConfirmation: Duration = .seconds(1.5)

    private enum CancelID { case subscription, copyConfirmation }

    public init() {}

    public var body: some ReducerOf<Self> {
        Scope(state: \.fileTree, action: \.fileTree) {
            FileTreeFeature()
        }
        Scope(state: \.diff, action: \.diff) {
            DiffFeature()
        }
        Scope(state: \.marking, action: \.marking) {
            MarkingFeature()
        }
        Reduce { state, action in
            switch action {
            case .onTask:
                state.isLoading = !state.hasLoaded
                return subscription(to: state)

            case .refreshRequested:
                state.isAskingAgain = true
                return subscription(to: state)

            case let .changedFilesResponse(.success(changes)):
                // A read that lands while a mark is still out caught the index mid-write: every
                // write rebuilds the hunk's whole region (ADR-009), so for those milliseconds the
                // file has nothing staged and *every* hunk of it reads unviewed — including ones
                // the reviewer never touched, which then visibly un-fold.
                //
                // Dropping it loses nothing: `.applied` restarts the subscription, and that read
                // is taken after the write has settled.
                guard state.marking.marksInFlight.isEmpty else { return .none }
                state.isLoading = false
                state.isAskingAgain = false
                state.loadFailure = nil
                // A token that starts failing after a read that worked is a second refusal, and
                // gets its own ask.
                state.hasReportedRefusedCredential = false
                state.apply(changes)
                return .none

            case let .changedFilesResponse(.failure(error)):
                state.isLoading = false
                state.isAskingAgain = false
                // The banner stays whatever the door does with this: cancelling the prompt has to
                // leave the reason readable.
                state.loadFailure = error.localizedDescription
                guard case .unauthorized = error as? ReviewError,
                      state.isPullRequest, !state.hasReportedRefusedCredential
                else { return .none }
                state.hasReportedRefusedCredential = true
                guard case let .pullRequest(locator) = state.review else { return .none }
                return .send(.delegate(.credentialRefused(pullRequest: locator.webURL)))

            case let .fileTree(.delegate(.selectionRequested(id, landing))):
                // A click while editing commits first — moving on is not the same gesture as the
                // `Esc` that throws the edit away — and the refusal lands after the selection so its
                // banner survives the clearing (ADR-010).
                let commit = state.diff.editor.commitBuffer()
                // Kept in step with `EditorFeature`'s own `.commitRequested`, so the two callers
                // of `commitBuffer` cannot drift. A click with no session open
                // reclamps nothing — there was no pin on the highlight to resolve.
                if commit?.needsReclamp == true {
                    state.diff.reclamp()
                }
                // Focus follows the pane the reviewer acted in, so `j` cannot go on moving
                // the highlight in a pane they have visibly left.
                state.setFocus(.fileList)
                state.selectFile(id, landingOn: landing)
                return effect(for: commit, in: state.review)

            case .fileTree:
                return .none

            case let .diff(.delegate(.rollOverRequested(offset))):
                // Stops at the ends of the tree instead of wrapping, exactly as the motions
                // within a file do.
                guard let neighbour = FileTreeFeature.step(
                    from: state.selectedFileID, by: offset, in: state.fileTree.fileOrder
                ), neighbour != state.selectedFileID else { return .none }
                state.selectFile(neighbour, landingOn: offset > 0 ? .firstHunk : .lastHunk)
                return .none

            case .diff(.delegate(.enteredLineMode)):
                state.setFocus(.lines)
                // Both retire unconditionally: `hunkMode` may already be gone (a mark retires it
                // too), and invalidating an already-invalidated tip is a no-op.
                return .run { [guidedTour] _ in
                    await guidedTour.retire(.hunkMode)
                    await guidedTour.retire(.lineMode)
                }

            case .diff(.editor(.delegate(.entered))):
                state.setFocus(.insert)
                return .none

            case .diff(.editor(.delegate(.exited))):
                // Back to the layer the session was opened from, so `Esc` still unwinds exactly
                // one ring: a session opened over a line cursor returns to it (ADR-008, ADR-010).
                state.setFocus(state.diff.lineMode == nil ? .diff : .lines)
                return .none

            case .diff(.editor(.delegate(.writeSettled))):
                // Nothing restarts the subscription on this path — nothing was committed, or the
                // write that would have came back refused — so the pin the session held on the
                // highlight resolves here: a live update may have taken the hunk.
                state.diff.reclamp()
                return .none

            case .diff(.editor(.delegate(.reReadRequested))):
                // Restarted rather than waiting for the FSEvents echo, so the re-diff
                // is immediate and deterministic — the shape `.context` already uses.
                return subscription(to: state)

            case let .diff(.editor(.delegate(.highlightAnchored(line)))):
                state.diff.anchorHighlight(atLine: line)
                return .none

            case let .diff(.comments(.delegate(.annotateRequested(annotation)))):
                // The child owns the draft and this feature owns the seam, so the call is made here
                // — and the review it belongs to is checked on the way back.
                return write(annotation, proposal: nil, to: state.review)

            case let .diff(.comments(.delegate(.proposalAdopted(proposal, annotation)))):
                state.beginPosting(proposal)
                return write(annotation, proposal: proposal, to: state.review)

            case let .commentSaved(result, annotation, review):
                // An answer from a review the reviewer has already left must not land in the one
                // that replaced it — a mark's rule, and the verdict's.
                guard review == state.review else { return .none }
                return commentSettled(result, annotation, proposal: nil, in: &state)

            case let .proposalPosted(result, annotation, proposal, review):
                // Settled whichever review is on screen now: the host has the words, and a store that kept
                // them would offer them again the next time the pull request opens.
                state.$postingProposals.withLock { _ = $0.remove(proposal) }
                if case .success = result {
                    state.updateProposals(of: review) { $0.removeAll { $0.id == proposal } }
                }
                guard review == state.review else { return .none }
                state.refreshThreads()
                return commentSettled(result, annotation, proposal: proposal, in: &state)

            case let .mcpRequested(request):
                return mcpRequested(request, in: &state)

            case .diff:
                return .none

            case let .marking(.delegate(.began(target, viewed))):
                let fold: Effect<Action> = DiffFeature.foldLocation(of: target).map {
                    .send(.diff(.markFoldApplied($0, viewed: viewed)))
                } ?? .none
                // Optimistic like the fold beside it: on a pull request the seam is a round trip,
                // and waiting for it before stepping would make every marked hunk a stall rather
                // than a tick.
                guard viewed, state.movesOnAfterMarking else { return fold }
                return .merge(fold, apply(.next, to: &state))

            case let .marking(.delegate(.applied(target, viewed))):
                state.applyMark(target, viewed: viewed)
                // Restarted for the reason `.editApplied` restarts, and one more: the watcher's
                // re-read is debounced and takes several round trips, so one already in flight
                // sampled the index *before* this write and would arrive to clear the checkbox and
                // un-fold the hunk — the visible re-flow a mark must never cause.
                return subscription(to: state)

            case let .marking(.delegate(.refused(target))):
                guard let location = DiffFeature.foldLocation(of: target) else { return .none }
                return .send(.diff(.markFoldReverted(location)))

            case .marking:
                return .none

            case .submit(.delegate(.finished)):
                state.submit = nil
                return .none

            case .submit(.delegate(.reReadRequested)):
                // Submitting moves the reviewer's own state on the host — the pending comments
                // are published and the baseline a later `.sinceLastReview` measures from is this
                // review — so what is on screen predates the answer (ADR-005).
                state.clearProposals()
                state.isAskingAgain = true
                return subscription(to: state)

            case .submit:
                return .none

            case let .keyPressed(input):
                return keyPressed(input, in: &state)

            case .helpToggled:
                // Inert while insert and while a card is up: each is a layer of its own, and
                // `Esc` owes its one answer to whichever is up (ADR-008). The welcome card is one
                // too, and binds no key of its own the `?` overlay could contend with — but the
                // pointer path here does not go through `dispatch(for:)`'s guard.
                guard state.focus != .insert, state.submit == nil, !state.isInfoVisible,
                      state.welcomeTourStep == nil
                else { return .none }
                state.toggleHelp()
                return .none

            case let .tourStepChanged(step):
                state.tourStep = step
                state.syncTourAnchor()
                return .none

            case .infoToggled:
                // The same rule from the other side: the button is live, so a card already up has
                // to refuse it rather than stack a second one over it. And nothing opens
                // before the read has answered — an ask that outlived the wait would put a card up
                // under the reviewer's hands a moment later. The welcome card refuses it too, for
                // `helpToggled`'s reason: the toolbar badge is a pointer path, not a key.
                guard state.focus != .insert, state.submit == nil, !state.isHelpVisible,
                      state.welcomeTourStep == nil,
                      state.isInfoOpen || state.pullRequest != nil
                else { return .none }
                let isOpening = !state.isInfoOpen
                state.toggleInfo()
                // Retired only where it is the live step: TipKit invalidates whether or not a tip
                // was ever shown, so retiring on every open would drop this step out of order for
                // a reviewer who reaches the badge before the tour walks here.
                guard isOpening, state.tourAnchor == .pullRequestInfo else { return .none }
                return .run { [guidedTour] _ in await guidedTour.retire(.pullRequestInfo) }

            case .pullRequestOpenRequested:
                guard case let .pullRequest(locator) = state.review else { return .none }
                return .run { [webBrowser] _ in webBrowser.open(locator.webURL) }

            case let .context(change):
                // Inert while insert: the reviewer is editing, not reading radius, and
                // the restart would waste the anchor the session holds (ADR-010).
                guard state.focus != .insert else { return .none }
                guard state.stepContext(change) else { return .none }
                return subscription(to: state)

            case .undoRequested:
                guard state.focus != .insert else { return .none }
                return .send(.diff(.editor(.undoRequested)))

            case let .pathCopied(path):
                state.copiedPath = path
                pasteboard.write(path)
                return .run { [clock] send in
                    try await clock.sleep(for: Self.copyConfirmation)
                    await send(.copyConfirmationFaded)
                }
                .cancellable(id: CancelID.copyConfirmation, cancelInFlight: true)

            case .copyConfirmationFaded:
                state.copiedPath = nil
                return .none

            case let .languageRequested(fileExtension):
                state.settleLanguageRequest(for: fileExtension)
                guard let mail = LanguageRequestContent(fileExtension: fileExtension).mailURL else { return .none }
                return .run { [webBrowser] _ in webBrowser.open(mail) }

            case let .languageRequestDismissed(fileExtension):
                state.settleLanguageRequest(for: fileExtension)
                return .none

            case .xcodeProjectRequested:
                state.xcodeProjectPanelRequests += 1
                return .none

            case let .xcodeProjectChosen(project):
                state.chooseXcodeProject(project)
                // Applied above it already, optimistically; this is the write behind it.
                if case let .workingTree(grant) = state.review {
                    workingTreeGrants.nameTarget(grant, project)
                }
                return .none

            case .delegate:
                return .none
            }
        }
        .ifLet(\.submit, action: \.submit) {
            SubmitReviewFeature()
        }
    }

    /// The write the click path fires directly, feeding its answer back through the same
    /// `EditorFeature` actions the key-driven commit uses, so the state mutation stays in one
    /// place regardless of which of the two ways in triggered it.
    private func effect(for commit: EditorFeature.State.Commit?, in review: ReviewRef) -> Effect<Action> {
        switch commit {
        case let .edit(edit):
            return .run { [reviewAdapter] send in
                do {
                    let outcome = try await reviewAdapter.write(review, .text(TextContribution(edit)))
                    await send(.diff(.editor(.editApplied(.success(outcome)))))
                } catch {
                    await send(.diff(.editor(.editApplied(.failure(error)))))
                }
            }

        case .nothing, .none:
            return .none
        }
    }

    /// Every key, and the whole of what one does. A sender says which key was pressed; this is
    /// the only place that knows what it means (ADR-008) — translated into a child action
    /// or, where the child cannot itself write the field involved, a direct call on its state.
    private func keyPressed(_ input: KeyInput, in state: inout State) -> Effect<Action> {
        switch state.dispatch(for: input) {
        case nil:
            return .none

        case let .motion(motion):
            // In insert only `ascend` means anything, and it throws the typed edit away — ⌘⏎ is
            // what writes it (ADR-010).
            if state.focus == .insert {
                guard motion == .ascend else { return .none }
                return .send(.diff(.editor(.discardRequested)))
            }
            // The verdict overlay answers before the panes do: while it is up, `j`/`k` step
            // the verdict and `Esc` closes it rather than unwinding the pane behind it
            // (ADR-008).
            if state.submit != nil {
                switch motion {
                case .next:
                    return .send(.submit(.nextVerdictRequested))

                case .previous:
                    return .send(.submit(.previousVerdictRequested))

                case .ascend:
                    // One ring at a time: `Esc` gives the keyboard back to the card and keeps what
                    // was typed, and only a second press takes the card off.
                    if state.submit?.isWritingComment == true {
                        return .send(.submit(.writingChanged(false)))
                    }
                    return .send(.submit(.cancelRequested))

                case .descend:
                    return .none
                }
            }
            // The pull request's card is the next layer out, in the order `ReviewView` stacks the
            // two: `j`/`k` step its description and `Esc` takes it off (ADR-008).
            if state.isInfoVisible {
                switch motion {
                case .next:
                    state.stepInfoScroll(by: 1)

                case .previous:
                    state.stepInfoScroll(by: -1)

                case .ascend:
                    state.toggleInfo()

                case .descend:
                    break
                }
                return .none
            }
            // The comment layer answers before the panes for the same reason, one ring further in:
            // while it is up `j`/`k` step its cursor and `Esc` leaves it.
            if state.diff.comments != nil {
                switch motion {
                case .next:
                    return .send(.diff(.comments(.selectionMoved(offset: 1))))

                case .previous:
                    return .send(.diff(.comments(.selectionMoved(offset: -1))))

                case .ascend:
                    // `Esc` leaves the layer in one press and takes an open draft with it: closing
                    // the layer is what discards the draft, nothing else holds it.
                    state.diff.comments = nil
                    return .none

                case .descend:
                    return .none
                }
            }
            if state.fileTree.isSearching {
                guard motion == .ascend else { return .none }
                state.fileTree.endSearch(clearing: true)
                return .none
            }
            return apply(motion, to: &state, closingTheReview: input == KeyInput(.escape))

        case .markToggled:
            // `Space` is a command, and which pane has focus decides whether it lands on
            // the highlighted hunk or on the selected file (ADR-008).
            guard let intent = state.markIntent() else { return .none }
            // A mark in hunk-mode is what `hunkMode`'s own tip teaches, so it retires the step —
            // only where it is the live one: TipKit invalidates whether or not a tip was ever
            // shown, so retiring on every hunk-mode mark would drop the step out of order for a
            // reviewer who reaches it before the tour walks here.
            let retireHunkMode: Effect<Action> = state.tourAnchor == .hunkMode
                ? .run { [guidedTour] _ in await guidedTour.retire(.hunkMode) }
                : .none
            return .merge(
                retireHunkMode,
                .send(.marking(.markRequested(intent.target, viewed: intent.viewed, review: state.review)))
            )

        case .returnKeyPressed:
            // The overlay's confirm outranks the panes' `Enter` for the reason its
            // motions do: while it is up the keyboard is driving it (ADR-008).
            if state.submit != nil {
                return .send(.submit(.confirmed))
            }
            if state.fileTree.isSearching {
                // Keeps the query and hands the keyboard back; `Esc` is the route that clears it.
                state.fileTree.endSearch(clearing: false)
                return .none
            }
            // `Enter`, dispatched by focus: the way inward on the file
            // list, a hunk fold on the diff.
            switch state.focus {
            case .fileList:
                // Read before the focus write below, which is what `tourAnchor`'s own `.fileMode`
                // case requires to still answer yes.
                let wasFileModeLive = state.tourAnchor == .fileMode
                state.setFocus(.diff)
                guard wasFileModeLive else { return .none }
                return .run { [guidedTour] _ in await guidedTour.retire(.fileMode) }

            case .diff:
                return .send(.diff(.foldToggled))

            case .lines, .insert:
                return .none
            }

        case .editStarted:
            return insertRequested(todo: false, in: &state)

        case .todoStarted:
            return insertRequested(todo: true, in: &state)

        case .commentsToggled:
            return .send(.diff(.commentsRequested))

        case .saveRequested:
            // The two surfaces ⌘⏎ keeps: the insert buffer goes into the file, the draft goes to the
            // host. Which one is open is the whole of what the key means (ADR-008).
            if state.focus == .insert {
                return .send(.diff(.editor(.commitRequested)))
            }
            return .send(.diff(.comments(.commitRequested)))

        case .filterToggled:
            // Nothing is asked of the seam: the filter only chooses which of the files already in
            // hand get rows, unlike `r` and the context steps.
            state.fileTree.toggleFilter()
            return .none

        case .searchStarted:
            // Nothing is asked of the seam: the query only chooses which files already in hand get
            // rows, exactly as `f` does.
            state.fileTree.startSearch()
            return .none

        case .rangeToggled:
            // A different question for the seam rather than something to do to the diff
            // already on screen — the shape a context step uses.
            state.toggleRange()
            return subscription(to: state)

        case .submitStarted:
            guard state.submit == nil else { return .none }
            let open = state.openProposalCounts
            state.submit = SubmitReviewFeature.State(
                review: state.review,
                openProposals: open.proposals,
                openHints: open.hints
            )
            return .none

        case .proposalAccepted:
            return acceptProposal(in: &state)

        case .proposalRejected:
            guard let id = state.diff.comments?.selection, !state.postingProposals.contains(id) else { return .none }
            state.setProposalState(id, to: .rejected)
            return .none

        case .helpToggled:
            state.toggleHelp()
            return .none

        case let .scroll(direction):
            return .send(.diff(.scrollRequested(direction)))

        case .openRequested:
            return openRequested(in: &state)

        case .tourDismissed:
            // Clears nothing in state: TipKit's own invalidation is what takes the card off
            // screen, and the view reports the next step back in through `tourStepChanged`.
            return .run { [guidedTour] _ in await guidedTour.retire(.welcome) }
        }
    }

    /// What the host is asked to hold: a reviewer's own words, or a proposal's. The answer is told
    /// apart only by what a success does with it.
    private func write(_ annotation: Annotation, proposal: String?, to review: ReviewRef) -> Effect<Action> {
        @Shared(.postingProposals) var posting: Set<String> = []
        return .run { [reviewAdapter, posting = $posting] send in
            // A write cut off by leaving the review never reaches `.proposalPosted`; the app-wide set must not
            // keep its id, or the proposal stays hidden and unpostable until the app quits.
            defer {
                if let proposal {
                    posting.withLock { _ = $0.remove(proposal) }
                }
            }
            let result: Result<Void, any Error>
            do {
                _ = try await reviewAdapter.write(review, .remark(annotation))
                result = .success(())
            } catch {
                result = .failure(error)
            }
            if let proposal {
                await send(.proposalPosted(result, annotation, proposal: proposal, review: review))
            } else {
                await send(.commentSaved(result, annotation, review: review))
            }
        }
    }

    /// What follows an answer from the host, for a comment the reviewer typed and a proposal they
    /// accepted alike.
    private func commentSettled(
        _ result: Result<Void, any Error>,
        _ annotation: Annotation,
        proposal: String?,
        in state: inout State
    ) -> Effect<Action> {
        // A selection gesture closes the layer, draft and all, so a write can outlive it. A
        // refusal with no layer left brings one back on the file the words belong to; one
        // that finds another file's layer parks in it rather than taking it away.
        if case .failure = result, state.diff.comments == nil {
            state.reopenComments(for: annotation)
        }
        switch result {
        case .success:
            // The comment is on the pull request now, so what is on screen predates it: the
            // same restart a landed write asks for (ADR-010's write gate).
            let answer: Effect<Action> = state.diff.comments?.path == annotation.path
                ? .send(.diff(.comments(.saved(result, annotation, proposal: proposal))))
                : .none
            return .merge(answer, subscription(to: state))

        case .failure:
            // An action sent into a child that is gone is a runtime warning; into
            // a layer that is there it always lands, whichever file that layer is of.
            guard state.diff.comments != nil else { return .none }
            return .send(.diff(.comments(.saved(result, annotation, proposal: proposal))))
        }
    }

    /// `⌘⏎` over a proposal: a hint is ticked off and goes nowhere, a proposal to the developer is
    /// posted as the comment it would have been had the reviewer typed it.
    private func acceptProposal(in state: inout State) -> Effect<Action> {
        guard let id = state.diff.comments?.selection, !state.postingProposals.contains(id),
              let proposal = state.proposals.first(where: { $0.id == id }), proposal.state == .proposed
        else { return .none }
        guard proposal.audience == .developer else {
            state.setProposalState(id, to: .done)
            return .none
        }
        let placement = proposal.placement(in: state.files, hostThreads: state.hostThreads)
        guard let annotation = proposal.annotation(at: placement) else { return .none }
        state.diff.comments?.beginSaving(annotation, proposal: id)
        state.beginPosting(id)
        return write(annotation, proposal: id, to: state.review)
    }

    /// `i` over a proposal: the composer opens on its words, and posting those takes the proposal out.
    private func editProposal(in state: inout State) -> Effect<Action> {
        guard let id = state.diff.comments?.selection, !state.postingProposals.contains(id),
              let proposal = state.proposals.first(where: { $0.id == id }),
              let annotation = proposal.annotation(at: proposal.placement(in: state.files, hostThreads: state.hostThreads))
        else { return .none }
        state.diff.comments?.openDraft(seeding: annotation, proposal: id)
        return .none
    }

    /// The one key that leaves the review: the file in Xcode over a working tree, the pull request's
    /// own diff in the browser over one — both, and everything each takes to resolve, are
    /// `ReviewAdapter.show`'s alone now (ADR-005).
    private func openRequested(in state: inout State) -> Effect<Action> {
        guard let path = state.fileHeader?.path else { return .none }
        return .run { [reviewAdapter, review = state.review, line = state.diff.editorLine] _ in
            try await reviewAdapter.show(review, path, line)
        } catch: { _, _ in
            // Unreachable today: only `show`'s `.unsupported` backstop can throw here, and
            // routing makes a mismatched ref impossible. Silent on purpose either way, and stage 5
            // revisits this once a stale durable
            // `GrantID` becomes a real, reachable throw.
        }
    }

    /// `i` and `t` are commands, not `descend`: navigation keys a reviewer mashes must
    /// never be able to start typing into their repository (ADR-010). The hunk to open is
    /// resolved here — the line layer's if the session opens from it, else the highlighted
    /// one — because both live in state the editor cannot read.
    private func insertRequested(todo: Bool, in state: inout State) -> Effect<Action> {
        // `i` over an open comment layer answers the remark under its cursor: the layer is what the
        // keyboard is driving, so the key is about what is in it. On a file with no comments there is
        // nothing to answer, and it falls through to writing the first one rather than doing nothing
        // — a key that is offered has to act.
        if state.diff.comments?.selection != nil, !todo {
            if state.diff.comments?.selectedProposal != nil {
                return editProposal(in: &state)
            }
            return .send(.diff(.comments(.replyRequested)))
        }
        // From a file row there is no hunk under the cursor, so the file itself is what the key is
        // about: a note at the top of it locally, a file-level comment on a pull request (ADR-010).
        if state.focus == .fileList {
            return wholeFileInsertRequested(todo: todo, in: &state)
        }
        guard state.focus == .diff || state.focus == .lines,
              let hunkID = state.diff.lineMode?.hunkID ?? state.diff.highlightedHunkID
        else { return .none }
        // Residue is staged content the working tree does not have, so there is nothing here for
        // an edit to land in (ADR-007).
        guard state.diff.selectedHunks.first(where: { $0.id == hunkID })?.isIndexResidue != true else {
            return .none
        }
        // A pull request has no file to type into, so both keys open the comment composer instead —
        // `i` with the hunk's lines to change, `t` with prose alone (ADR-010).
        guard !state.isPullRequest else {
            let hunk = todo ? nil : state.diff.selectedHunks.first { $0.id == hunkID }
            // Same seed as the working tree's `EditSession` anchor (ADR-003) — the mode is a
            // different surface for the same place, not a different rule for finding it.
            let line = state.diff.composerEntryLine(for: hunkID)
            if state.diff.comments == nil {
                state.diff.toggleComments()
            }
            return .send(.diff(.comments(.draftRequested(seedingHunk: hunk, at: line))))
        }
        // Line-mode's own cursor where there is one, else the hunk's seed from where the reviewer
        // was scrolled to when they entered (ADR-003) — the same rule `l` seeds its cursor from.
        let cursor = state.diff.lineMode?.cursor ?? state.diff.hunkEntryLine(for: hunkID)
        return .send(.diff(.editor(.insertRequested(todo: todo, hunkID: hunkID, at: cursor))))
    }

    /// `i` and `t` in file-mode, where the remark is about the whole file: a session at the top of
    /// it over a working tree, and the same comment layer a hunk's opens over a pull request — with
    /// a draft the host anchors to the file (ADR-010).
    private func wholeFileInsertRequested(todo: Bool, in state: inout State) -> Effect<Action> {
        guard state.selectedFileID != nil else { return .none }
        guard !state.isPullRequest else {
            if state.diff.comments == nil {
                state.diff.toggleComments()
            }
            return .send(.diff(.comments(.draftRequested(seedingHunk: nil, at: nil))))
        }
        return .send(.diff(.editor(.fileInsertRequested(todo: todo))))
    }

    /// The keymap, split by focus first: `j` walks files in one pane and hunks in the
    /// other, and neither may reach across.
    ///
    /// `closingTheReview` is the one place a motion reads the *cap* rather than the motion, and
    /// the ring it would cross is why: leaving for the chooser is the only `ascend` that takes the
    /// whole review off, so `Esc` asks for it and `h`/`←` do not (ADR-010's rule, one layer further
    /// out). A step the mark spends is never that press, which is what the default stands for.
    private func apply(
        _ motion: ReviewMotion,
        to state: inout State,
        closingTheReview: Bool = false
    ) -> Effect<Action> {
        // `dispatch(for:)` has already made every other key inert, so `ascend` is the only
        // motion that gets here with the overlay up — and it spends the press taking it off
        // rather than unwinding the pane behind it (ADR-008).
        if state.isHelpVisible {
            state.toggleHelp()
            return .none
        }
        // `dispatch(for:)` has already narrowed this to `ascend`: the request is abandoned in
        // place, not answered by a layer change nothing has actually opened yet (ADR-010).
        if state.diff.editor.isOpeningSession {
            return .send(.diff(.editor(.openCancelled)))
        }

        switch state.focus {
        case .fileList:
            switch motion {
            case .next:
                state.selectFile(FileTreeFeature.step(from: state.selectedFileID, by: 1, in: state.fileTree.fileOrder))

            case .previous:
                state.selectFile(FileTreeFeature.step(from: state.selectedFileID, by: -1, in: state.fileTree.fileOrder))

            case .descend:
                // Read before the focus write below, for `returnKeyPressed`'s own reason.
                let wasFileModeLive = state.tourAnchor == .fileMode
                state.setFocus(.diff)
                guard wasFileModeLive else { return .none }
                return .run { [guidedTour] _ in await guidedTour.retire(.fileMode) }

            case .ascend:
                // The ring outside file-mode is the chooser, and leaving is the parent's to carry
                // out — but only `Esc` asks for it: `h` and `←` are walked constantly and must not
                // close the review by overshooting the outermost ring.
                guard closingTheReview else { return .none }
                // Cleared here, ahead of the parent nilling this state: `.searchable` writes its
                // own text binding back to `""` one render after that, into a store `ifLet` has
                // already released, and the query has to already read empty by then or that write
                // is a live send into a state that is gone (issue #183).
                state.fileTree.endSearch(clearing: true)
                return .send(.delegate(.leftForChooser))
            }
            return .none

        case .diff:
            switch motion {
            case .next:
                return .send(.diff(.nextAtomRequested))

            case .previous:
                return .send(.diff(.previousAtomRequested))

            case .descend:
                // Un-folds a fully viewed file's hunks for the second read —
                // else one ring further in: the highlighted hunk's lines.
                return .send(.diff(.descendRequested))

            case .ascend:
                state.setFocus(.fileList)
                return .none
            }

        case .lines:
            switch motion {
            case .next:
                return .send(.diff(.lineMode(.nextLineRequested)))

            case .previous:
                return .send(.diff(.lineMode(.previousLineRequested)))

            case .descend:
                // The innermost place a motion reaches — there is nothing further in.
                return .none

            case .ascend:
                // One layer back out — the highlight still stands where the reviewer left it,
                // so `Esc` unwinds exactly one ring (ADR-008).
                state.diff.lineMode = nil
                state.setFocus(.diff)
                return .none
            }

        case .insert:
            // Handled before dispatch: `ascend` commits, everything else is inert.
            return .none
        }
    }

    /// No subscription restart, unlike an edit's: the mark's value is already in the state, and
    /// the watcher sees the index change by itself — `[ChangedFile]` equality includes viewed, so
    /// a `git add` that changes no diff content is precisely not nothing (ADR-009).
    private func subscription(to state: State) -> Effect<Action> {
        let (review, context, range) = (state.review, state.context, state.range)
        return .run { [reviewAdapter] send in
            for await result in reviewAdapter.changes(review, context, range) {
                await send(.changedFilesResponse(result))
            }
        }
        .cancellable(id: CancelID.subscription, cancelInFlight: true)
    }
}

extension ReviewFeature.State {
    /// The step whose anchor is actually on screen right now — the tour's own order, narrowed by
    /// the mode the reviewer is in.
    var tourAnchor: TourStep? {
        switch tourStep {
        // The chooser's step, anchored on a button no review has.
        case .openRepository: nil
        case .welcome: .welcome
        case .fileMode: focus == .fileList ? .fileMode : nil
        case .hunkMode, .lineMode: focus == .diff ? tourStep : nil
        case .pullRequestInfo: isPullRequest ? .pullRequestInfo : nil
        case nil: nil
        }
    }

    /// Whether the welcome card is the thing on screen — the one step that silences the review.
    var welcomeTourStep: TourStep? { tourAnchor == .welcome ? .welcome : nil }

    /// Which row the bar shows. Exhaustive over `Focus` on purpose: a layer cannot arrive
    /// without a hint row to go with it — the check that caught insert having none (ADR-008).
    var hintContext: HintContext {
        // The innermost layer answers first: it silences `?`, so the two can never be up together
        // (ADR-008).
        if let submit { return submit.isWritingComment ? .verdictComment : .verdict }
        if isInfoVisible { return .info }
        if welcomeTourStep != nil { return .tour }
        guard !isHelpVisible else { return .help }
        // Ahead of the `Focus` switch, exactly as `help` is: the layer is not a pane, and while it is
        // up the bar has to advertise its keys rather than the pane's.
        if let comments = diff.comments {
            if comments.hasDraft { return .commentDraft }
            guard let proposal = comments.selectedProposal else { return .comments }
            if proposal.audience == .reviewer { return .reviewerHint }
            return comments.selectedThread?.isOutdated == true ? .outdatedProposal : .proposal
        }
        // The field is a layer over the pane: while it is up the bar has to advertise its keys
        // rather than the pane's.
        if fileTree.isSearching { return .fileSearch }
        return switch focus {
        case .fileList: .fileList
        case .diff: .diff
        case .lines: .diffLines
        case .insert: .diffInsert
        }
    }
}
