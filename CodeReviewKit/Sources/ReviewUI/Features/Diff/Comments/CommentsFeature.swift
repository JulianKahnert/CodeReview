import ComposableArchitecture
import Foundation
import Models

/// The comment layer over one file's diff (issue #58): the threads already on it, which one the
/// cursor is on, and the draft being written. `.ifLet` under `DiffFeature`, beside `lineMode` and for
/// `lineMode`'s reason — the popover is anchored at a diff row and its markers are resolved inside
/// `hunkContents`, and TCA siblings cannot read each other.
///
/// Not a `Focus` case: while it is up the keyboard is driving neither pane, and the pane it returns
/// to is the one it left — the verdict overlay's rule, one ring further in.
@Reducer
public struct CommentsFeature {
    @ObservableState
    public struct State: Equatable {
        /// This file's threads, pushed in by `DiffFeature` — a plain copy, never a box the parent
        /// and this feature both point at.
        public private(set) var threads: [ReviewThread]
        public let path: ChangedFile.ID
        public private(set) var selection: ReviewThread.ID?
        private(set) var draft: CommentDraft?
        /// Counts the drafts opened here, so each gets a row id of its own (ADR-010).
        private var serial = 0
        /// The host's own words when it refused the draft, verbatim.
        private(set) var failure: String?
        /// The comment that has left for the host, kept so the words stay on screen while they are
        /// on their way.
        private(set) var pending: Pending?
        /// `c` on a file with no comments opens the empty state deliberately, so a live update that
        /// still finds none must not take it off the screen.
        private let openedEmpty: Bool

        /// A comment between `⌘⏎` and the host having it on screen: the words as they were sent, and
        /// how far they got.
        struct Pending: Equatable {
            let annotation: Annotation
            /// The proposal these words are the posting of, which stays in the store until the host has them.
            var proposalID: String?
            /// The host's sentence, set only where the composer was not free to take the words back.
            var failure: String?
            /// The host has it; the row stays until the next read replaces it with the real comment.
            var isSent = false
        }

        /// True from the moment a draft leaves for the seam until it answers, which is what stops a
        /// second `⌘⏎` writing the same comment twice.
        var isSaving: Bool {
            guard let pending else { return false }
            return pending.failure == nil && !pending.isSent
        }

        /// `selecting` is the thread a re-opened layer has to land on — the one a refused *reply*
        /// belongs to, which is rarely the first.
        init(threads: [ReviewThread], path: ChangedFile.ID, selecting threadID: ReviewThread.ID? = nil) {
            self.threads = threads
            self.path = path
            let ordered = Self.ordered(threads)
            selection = ordered.first { $0.id == threadID }?.id ?? ordered.first?.id
            openedEmpty = threads.isEmpty
        }

        /// Display order, which is also the order `j` and `k` walk: the anchored threads in diff
        /// order, then the settled ones, then what the host no longer places, then the file's own.
        /// Resolved here rather than in the content layer because the motion reads it too.
        static func ordered(_ threads: [ReviewThread]) -> [ReviewThread] {
            threads.enumerated()
                .sorted { left, right in
                    let keys = (rank(of: left.element), rank(of: right.element))
                    guard keys.0 == keys.1 else { return keys.0 < keys.1 }
                    // Stable within a bucket: the host's own order, so a re-read cannot reshuffle
                    // two threads that say nothing about which comes first.
                    return left.offset < right.offset
                }
                .map(\.element)
        }

        /// The bucket, the line within it, and at one line the priority Claude Code gave. A resolved thread is settled
        /// whether or not the host also calls it outdated, so resolution is checked first.
        private static func rank(of thread: ReviewThread) -> (Int, Int, Int) {
            let priority = priorityRank(of: thread)
            if thread.isResolved { return (1, thread.line ?? 0, priority) }
            if thread.isOutdated { return (2, thread.line ?? 0, priority) }
            guard let line = thread.line else { return (3, 0, priority) }
            return (0, line, priority)
        }

        private static func priorityRank(of thread: ReviewThread) -> Int {
            switch thread.comments.first?.proposal?.priority {
            case .medium: 1
            case .low: 2
            case .high, nil: 0
            }
        }

        /// What the list shows and `j` and `k` walk. A proposal on its way to the host is left out: its
        /// words are already on screen as the pending row.
        var orderedThreads: [ReviewThread] {
            let hidden = pending.flatMap { $0.failure == nil ? $0.proposalID : nil }
            return Self.ordered(threads).filter { $0.id != hidden }
        }

        /// Whether the composer is open — read by the parent to decide what `Esc` means, and by the
        /// view to decide whether the review may hold the keyboard.
        public var hasDraft: Bool { draft != nil }

        var selectedThread: ReviewThread? {
            guard let selection else { return nil }
            return threads.first { $0.id == selection }
        }

        /// Claude Code's side of the selected thread, when it is one of its proposals or hints.
        var selectedProposal: ReviewThread.Proposal? {
            selectedThread?.comments.first?.proposal
        }

        /// The proposal under the cursor while nothing is being typed or sent, which is when the
        /// reviewer can judge it.
        private var judgeable: (proposal: ReviewThread.Proposal, isOutdated: Bool)? {
            guard draft == nil, !isSaving, let thread = selectedThread,
                  let proposal = thread.comments.first?.proposal, proposal.state == .proposed
            else { return nil }
            return (proposal, thread.isOutdated)
        }

        /// `⌘⏎`: a proposal to the developer that still fits the diff is posted, and a hint is ticked off.
        var canJudgeWithReturn: Bool {
            guard let judgeable else { return false }
            return judgeable.proposal.audience == .reviewer || !judgeable.isOutdated
        }

        /// `i`: the proposals `⌘⏎` posts, now with the words open to change.
        var canEdit: Bool {
            judgeable.map { $0.proposal.audience == .developer && !$0.isOutdated } ?? false
        }

        /// `x`: any proposal to the developer, whether or not it still fits.
        var canReject: Bool {
            judgeable?.proposal.audience == .developer
        }

        /// Which new-side line the popover points at, or `nil` for a thread the diff does not render
        /// — the removed side, an outdated thread, the file itself. Such a thread is never moved to a
        /// substitute row.
        var anchorLine: Int? {
            if let draft, let line = draft.line { return line }
            return selectedThread?.markableLine
        }

        /// `DiffFeature`'s write, filtered to this file. The selection survives an update that kept
        /// its thread and falls back to the first entry when it did not; `false` says the layer has
        /// nothing left to show, which is what tells the parent to close it — a child cannot remove
        /// itself.
        @discardableResult
        mutating func setThreads(_ threads: [ReviewThread]) -> Bool {
            // This is the read that brings the comment itself, so the row standing in for it goes.
            // A refused one survives: it is the only remaining account of the words.
            if pending?.isSent == true {
                pending = nil
            }
            self.threads = threads.filter { $0.path == path }
            guard let first = orderedThreads.first else {
                return draft != nil || pending != nil || openedEmpty
            }
            if selection == nil || !self.threads.contains(where: { $0.id == selection }) {
                selection = first.id
            }
            return true
        }

        /// Lands on the thread the mouse named. Silent about one this layer does not hold, and
        /// about no name at all — the file's chip says *open*, not *go somewhere else*.
        mutating func select(_ threadID: ReviewThread.ID?) {
            guard let threadID, threads.contains(where: { $0.id == threadID }) else { return }
            selection = threadID
        }

        mutating func moveSelection(by offset: Int) {
            let order = orderedThreads.map(\.id)
            selection = FileTreeFeature.step(from: selection, by: offset, in: order) ?? selection
        }

        /// Opens the composer. Silent no-op when there is nothing to write about — no thread
        /// selected to answer.
        mutating func openDraft(replying: Bool, seedingHunk hunk: DiffHunk?, at line: Int?) {
            guard draft == nil, !isSaving else { return }
            let target: Annotation.Target?
            if replying {
                target = selection.map { .reply(threadID: $0) }
            } else {
                // A new thread with no line is the file's own, which is GitHub's model too: a
                // thread it cannot place at a line carries `subjectType: FILE`.
                target = line.map { .newThread(line: $0) } ?? .wholeFile
            }
            guard let target else { return }
            serial += 1
            failure = nil
            draft = CommentDraft(
                target: target,
                suggestion: hunk.flatMap(CommentDraft.Suggestion.init(seeding:)),
                serial: serial
            )
        }

        /// Opens the composer on a proposal's words, so the reviewer can change them before they go
        /// to the host. `proposal` is taken out of the store once they have.
        mutating func openDraft(seeding annotation: Annotation, proposal: String) {
            guard draft == nil, !isSaving else { return }
            serial += 1
            failure = nil
            draft = CommentDraft(
                target: annotation.target,
                body: annotation.text,
                suggestion: annotation.suggestion.map(CommentDraft.Suggestion.init),
                proposalID: proposal,
                serial: serial
            )
        }

        mutating func updateBody(_ text: String) {
            draft?.body = text
        }

        mutating func updateSuggestion(_ text: String) {
            draft?.suggestion?.buffer = text
        }

        /// Ends the draft and returns what to write, `nil` when it writes nothing — which is also
        /// how `Esc` leaves: the composer always closes, whatever it had in it.
        mutating func closeDraft() -> Annotation? {
            guard let draft else { return nil }
            self.draft = nil
            return draft.annotation(in: path)
        }

        mutating func beginSaving(_ annotation: Annotation, proposal: String? = nil) {
            pending = Pending(annotation: annotation, proposalID: proposal)
            failure = nil
        }

        /// The host has the comment. The row stays until the read that brings the real one replaces
        /// it — clearing it here is what makes the comment blink out and back in. Matched on the
        /// annotation, because a layer can be holding another file's refusal.
        mutating func finishSaving(_ annotation: Annotation) {
            guard pending?.annotation == annotation else { return }
            pending?.isSent = true
        }

        /// The comment was refused: the host's sentence is shown and the reviewer's words are put
        /// back in the composer — nothing they typed is lost. Where the composer is not free to take
        /// them — a second draft is being written, or these words belong to another file — they stay
        /// in the list instead, as the refused entry.
        mutating func rejectSaving(_ annotation: Annotation, proposal: String? = nil, with error: any Error) {
            // The words come back with the proposal they were the posting of — from the answer, for a
            // layer that was left and re-opened since — so a second ⌘⏎ still takes it out of the store.
            let proposal = proposal ?? (pending?.annotation == annotation ? pending?.proposalID : nil)
            guard draft == nil, annotation.path == path else {
                pending = Pending(annotation: annotation, proposalID: proposal, failure: error.localizedDescription)
                return
            }
            pending = nil
            failure = error.localizedDescription
            serial += 1
            draft = CommentDraft(
                target: annotation.target,
                body: annotation.text,
                suggestion: annotation.suggestion.map(CommentDraft.Suggestion.init),
                proposalID: proposal,
                serial: serial
            )
        }
    }

    public enum Action {
        case selectionMoved(offset: Int)
        case replyRequested
        /// `seedingHunk` is the hunk whose new side becomes the suggestion — absent for `t`, and for
        /// every reply, which GitHub gives nowhere to hang one.
        case draftRequested(seedingHunk: DiffHunk?, at: Int?)
        case bodyChanged(String)
        case suggestionChanged(String)
        case commitRequested
        case discarded
        /// The seam's answer, handed down by the parent — which is also where the review it belongs
        /// to is checked, since this feature holds no URL.
        case saved(Result<Void, any Error>, Annotation, proposal: String? = nil)
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            /// The draft is finished and has something in it. The parent owns the seam and the
            /// repository, so it makes the call and hands the answer back.
            case annotateRequested(Annotation)
            /// The same, for a draft that began as a proposal: the parent also takes that proposal out
            /// of the store once the host has the words.
            case proposalAdopted(String, Annotation)
        }
    }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .selectionMoved(offset):
                state.moveSelection(by: offset)
                return .none

            case .replyRequested:
                state.openDraft(replying: true, seedingHunk: nil, at: nil)
                return .none

            case let .draftRequested(hunk, line):
                state.openDraft(replying: false, seedingHunk: hunk, at: line)
                return .none

            case let .bodyChanged(text):
                state.updateBody(text)
                return .none

            case let .suggestionChanged(text):
                state.updateSuggestion(text)
                return .none

            case .commitRequested:
                let proposal = state.draft?.proposalID
                guard !state.isSaving, let annotation = state.closeDraft() else { return .none }
                state.beginSaving(annotation, proposal: proposal)
                guard let proposal else { return .send(.delegate(.annotateRequested(annotation))) }
                return .send(.delegate(.proposalAdopted(proposal, annotation)))

            case .discarded:
                // The draft and nothing else: a comment already on its way to the host is not called
                // back by throwing the composer away — the pending entry still accounts for it, and
                // the answer brings its own layer if it has to.
                _ = state.closeDraft()
                return .none

            case let .saved(.success, annotation, _):
                state.finishSaving(annotation)
                return .none

            case let .saved(.failure(error), annotation, proposal):
                state.rejectSaving(annotation, proposal: proposal, with: error)
                return .none

            case .delegate:
                return .none
            }
        }
    }
}

extension ReviewThread {
    /// The line the layer sorts by, on whichever side the thread hangs.
    var line: Int? {
        guard case let .line(line, _) = anchor else { return nil }
        return line
    }
}
