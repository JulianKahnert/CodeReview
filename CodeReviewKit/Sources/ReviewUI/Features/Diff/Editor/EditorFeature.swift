import ComposableArchitecture
import Foundation
import Models

/// The insert-mode session (ADR-010) and the one-level undo that follows it. `Scope`d rather than
/// `.ifLet`, unlike the line layer: `pendingUndo`, `editFailure`, `rejectedBuffer` and
/// `isSettlingEdit` all outlive the session they came from, so the feature is always present and
/// the *session* is the optional inside it.
///
/// `focus` stays on `ReviewFeature`, which is why every transition here answers through a
/// `delegate` rather than writing it directly: `.entered`/`.exited` tell the parent when to move
/// into and out of `.insert`, and it decides the layer to return to from `state.diff.lineMode`.
@Reducer
public struct EditorFeature {
    @ObservableState
    public struct State: Equatable {
        private(set) var files: [ChangedFile]
        private(set) var selectedFileID: ChangedFile.ID?
        let review: ReviewRef

        /// The in-flight insert session (ADR-010). Session state, not derived state, so a
        /// live update cannot rewrite the buffer under the reviewer.
        private(set) var session: EditSession?
        /// True from `insertRequested`/`fileInsertRequested` until the read they spent answers,
        /// success or failure — what keeps a second press from starting a second read while one is
        /// already in flight (ADR-010). Written by the reducer's own body, the way `editFailure` is.
        var isOpeningSession = false
        /// Counts the sessions this review has opened, so each one can identify its own
        /// editor row. Monotonic on purpose: a returning session must not look like the
        /// one before it (ADR-010). Lives here, never on the optional `session`, which is
        /// precisely why this feature is `Scope`d rather than `.ifLet`.
        private(set) var serial = 0
        /// The commit or undo the seam is answering.
        private(set) var inFlightEdit: FileEdit?
        /// True from the moment a write leaves for the seam until the diff that write produced
        /// is on screen — which is one subprocess round trip *past* the seam's answer. That
        /// whole stretch is what keeps a second session from opening over a hunk the write has
        /// already invalidated (ADR-010).
        private(set) var isSettlingEdit = false
        /// The last commit's inverse — one level, no redo (ADR-010). It carries its own
        /// precondition, so a stale undo is refused rather than clobbering newer content.
        var pendingUndo: FileEdit?
        /// What the reviewer typed when a commit was refused, kept so the text survives
        /// whatever raced them. Cleared by the next session or selection change.
        var rejectedBuffer: String?
        /// The refused write's message — shown beside the content, as `loadFailure` is,
        /// but on its own field so a later successful re-read cannot wipe it.
        var editFailure: String?

        public init(
            files: [ChangedFile] = [],
            selectedFileID: ChangedFile.ID? = nil,
            review: ReviewRef
        ) {
            self.files = files
            self.selectedFileID = selectedFileID
            self.review = review
        }

        /// `DiffFeature`'s copy of the parent's diff, passed on.
        mutating func setFiles(_ files: [ChangedFile]) {
            self.files = files
        }

        mutating func setSelectedFileID(_ id: ChangedFile.ID?) {
            selectedFileID = id
        }

        /// Edit ▸ Undo's enablement — the App target cannot see `pendingUndo`. False while a
        /// write is in flight, and false while the verdict overlay is up (checked by the parent):
        /// ⌘Z is a menu equivalent, and a menu equivalent fires ahead of the responder chain — the
        /// one key that bypasses `dispatch(for:)` (ADR-008).
        var canUndoLastEdit: Bool { pendingUndo != nil && inFlightEdit == nil }

        private var selectedFile: ChangedFile? {
            guard let selectedFileID else { return nil }
            return files.first { $0.id == selectedFileID }
        }

        /// The path a session would open over — what the read is asked for, resolved here since
        /// `selectedFile` is private to this state (ADR-010).
        var selectedPath: String? { selectedFile?.path }

        /// A refused write, shown beside the content, with the reviewer's rejected text kept
        /// behind its Copy affordance (ADR-010).
        public var editFailureBanner: EditFailureContent? {
            editFailure.map { EditFailureContent(detail: $0, rejectedBuffer: rejectedBuffer) }
        }

        /// The diff band's fallback while a live update took the file out of the diff
        /// mid-session: the pane still has to say what is being edited (ADR-010).
        public var editingTitle: String? {
            guard selectedFile == nil else { return nil }
            return session?.path
        }

        /// Whether `i`/`t` can still open a session over `hunkID`, checked before the read that
        /// would build it is spent, and once more when it answers (ADR-010): a live update can
        /// invalidate this while the read is in flight, and `isOpeningSession` has to gate the
        /// request exactly as strictly as `session == nil` does, or a second press inside one
        /// read would start a second one. Two guards beyond that are deliberate: a deleted file is
        /// refused ("editing" it would re-create it), a folded hunk is not — the buffer comes from
        /// the whole file either way.
        func canOpenInsert(overHunk hunkID: DiffHunk.ID) -> Bool {
            guard session == nil, !isSettlingEdit, !isOpeningSession,
                  let file = selectedFile, file.change != .deleted
            else { return false }
            return file.hunks.contains { $0.id == hunkID }
        }

        /// `hunkID` is resolved by the parent — the line layer's hunk if the session opens from
        /// it, else the highlighted one — because both live in sibling state this feature cannot
        /// read.
        mutating func enterInsert(todo: Bool, hunkID: DiffHunk.ID, at cursor: DiffLine.ID?, content: FileText) {
            guard canOpenInsert(overHunk: hunkID),
                  let file = selectedFile,
                  let hunk = file.hunks.first(where: { $0.id == hunkID }),
                  let newSession = EditSession(
                      file: file,
                      hunk: hunk,
                      todo: todo,
                      at: cursor,
                      serial: serial + 1,
                      content: content
                  )
            else { return }
            rejectedBuffer = nil
            editFailure = nil
            serial = newSession.serial
            session = newSession
        }

        /// The two things a file-row session needs before a read is worth spending: nothing
        /// already open, and a file that can take one at all (ADR-010). Writes the banner and
        /// returns `false` when the file refuses outright, so a binary or deleted file never
        /// costs a read; `false` with no banner change when there is nothing selected or a
        /// session — or a read — is already under way.
        mutating func prepareFileInsert() -> Bool {
            guard session == nil, !isSettlingEdit, !isOpeningSession, let file = selectedFile else { return false }
            if let refusal = file.wholeFileEditRefusal {
                editFailure = refusal.localizedDescription
                return false
            }
            rejectedBuffer = nil
            editFailure = nil
            return true
        }

        /// The file-anchored session, from a file row: line 1 (ADR-010). Its one refusal is
        /// *said* rather than swallowed by `prepareFileInsert`, before a read is ever asked for —
        /// the file row's hint offers the key whatever the file is (ADR-007).
        mutating func enterFileInsert(todo: Bool, content: FileText) {
            guard session == nil, !isSettlingEdit, let file = selectedFile,
                  file.wholeFileEditRefusal == nil
            else { return }
            rejectedBuffer = nil
            editFailure = nil
            serial += 1
            session = EditSession(file: file, todo: todo, serial: serial, content: content)
        }

        mutating func updateBuffer(_ text: String) {
            session?.buffer = text
        }

        /// What leaving insert has to be written, if anything. One sink, since insert is the working
        /// tree's surface alone: a pull request's authoring is a comment, and comments do not come
        /// through here.
        enum Commit: Equatable, Sendable {
            case edit(FileEdit)
            /// An untouched buffer, or a marker with no instruction after it (ADR-010).
            case nothing

            /// Nothing was committed, so nothing will arrive later to trigger a re-clamp: the pin
            /// the session held on the highlight has to resolve right here. Read by both callers
            /// of `commitBuffer` — the key-driven commit and the parent's click orchestration —
            /// so which `Commit` needs one cannot drift between them.
            var needsReclamp: Bool {
                if case .nothing = self { return true }
                return false
            }
        }

        /// Ends the session unconditionally — `Esc` must always leave insert, refused or not —
        /// and returns what to write, `.nothing` when the buffer commits nothing. `nil` when
        /// there was no session to end, which is what tells the parent not to move focus.
        @discardableResult
        mutating func commitBuffer() -> Commit? {
            guard let session else { return nil }
            self.session = nil
            guard let edit = session.commitEdit() else { return .nothing }
            inFlightEdit = edit
            isSettlingEdit = true
            return .edit(edit)
        }

        /// Ends the session and writes nothing at all: `Esc` throws the typed edit away, immediately
        /// and with no second press (ADR-010). `false` when there was no session to end.
        @discardableResult
        mutating func discardBuffer() -> Bool {
            guard session != nil else { return false }
            session = nil
            return true
        }

        /// Returns the new-side line the highlight should anchor to, when the edit landed on the
        /// file still selected — `nil` otherwise, and always when there was nothing in flight.
        mutating func finishCommit(_ outcome: WriteOutcome) -> Int? {
            guard let edit = inFlightEdit else { return nil }
            inFlightEdit = nil
            // A posted suggestion wrote nothing into the pull request, so there is no inverse to
            // offer: retracting a pending comment is GitHub's own affordance, and an undo
            // here would either post a second suggestion or claim the file changed under the
            // reviewer. `write`'s answer is what tells the two apart, not the review's own shape.
            if case let .written(inverse) = outcome {
                pendingUndo = inverse
            }
            // The re-read may merge or split hunks; the line survives that where the
            // hunk id does not (ADR-003).
            return selectedFileID == edit.path ? edit.lines.lowerBound : nil
        }

        /// The file is untouched; the reviewer's text survives behind the banner.
        mutating func rejectCommit(with error: any Error) {
            guard let edit = inFlightEdit else { return }
            inFlightEdit = nil
            // Nothing was written, so there is no re-diff to wait for and the gate opens here.
            isSettlingEdit = false
            rejectedBuffer = edit.replacement.joined(separator: "\n")
            editFailure = error.localizedDescription
        }

        /// One level: taken, the undo is gone whether the write lands or is refused. The
        /// `focus != .insert` half of the original guard is the parent's, before it translates
        /// the menu's `undoRequested` down here.
        @discardableResult
        mutating func takeUndo() -> FileEdit? {
            guard inFlightEdit == nil, let undo = pendingUndo else { return nil }
            pendingUndo = nil
            inFlightEdit = undo
            isSettlingEdit = true
            return undo
        }

        mutating func finishUndo() -> Int? {
            guard let edit = inFlightEdit else { return nil }
            inFlightEdit = nil
            return selectedFileID == edit.path ? edit.lines.lowerBound : nil
        }

        /// Guarded like its three siblings: a late answer from a review the reviewer has already
        /// left must not nil out a write that genuinely is in flight in the review that replaced it.
        mutating func rejectUndo(with error: any Error) {
            guard inFlightEdit != nil else { return }
            inFlightEdit = nil
            isSettlingEdit = false
            editFailure = error.localizedDescription
        }

        /// The gate a settling edit holds opens the moment the diff it produced is on screen —
        /// called by the parent at the top of `apply`, since that answer is read there first.
        mutating func settleOnRead() {
            isSettlingEdit = false
        }

        /// A refused write's banner belongs to the place it happened: the
        /// clearing that belongs to leaving the selected file, part of the parent's selection
        /// orchestration.
        mutating func selectionWillChange() {
            rejectedBuffer = nil
            editFailure = nil
        }
    }

    public enum Action {
        case insertRequested(todo: Bool, hunkID: DiffHunk.ID, at: DiffLine.ID?)
        /// The same two keys from a file row, where there is no hunk to open over (ADR-010).
        case fileInsertRequested(todo: Bool)
        /// The read `insertRequested`/`fileInsertRequested` spent has answered: `hunkID` is
        /// `nil` for a file-row session, so this one case builds either shape (ADR-010). `path`
        /// is the file the read was spent on, checked against the current selection below: a
        /// click elsewhere while the read is in flight is not gated by `isOpeningSession` (it
        /// answers straight from the file tree), so a late answer for a file the reviewer left
        /// must not open a session over whatever is selected now.
        case sessionOpened(Result<FileText, any Error>, todo: Bool, hunkID: DiffHunk.ID?, at: DiffLine.ID?, path: String)
        /// The editor writing back; reducer-owned so a commit test can assert the buffer.
        case bufferChanged(String)
        case commitRequested
        /// `Esc`: the session ends and nothing is written (ADR-010).
        case discardRequested
        /// Edit ▸ Undo, already gated by focus at the parent.
        case undoRequested
        case editApplied(Result<WriteOutcome, any Error>)
        case undoApplied(Result<WriteOutcome, any Error>)
        /// `Esc` while the read is still in flight: the reviewer left before anything opened, so
        /// the read is abandoned and its answer, whenever it lands, is discarded (ADR-010).
        case openCancelled
        case delegate(Delegate)

        @CasePathable
        public enum Delegate {
            /// A session opened: the parent moves `focus` to `.insert`.
            case entered
            /// A session closed, refused or not: the parent returns `focus` to whichever layer
            /// it was opened from. Focus only — see `writeSettled` for the highlight.
            case exited
            /// Nothing is coming to re-derive the highlight — no session ever opened over it
            /// (`commitBuffer` had nothing to commit) or the write that would have came back
            /// refused — so the parent re-clamps it here and now (ADR-010). Distinct
            /// from `exited`: a refusal answers well after the session already ended and must not
            /// re-open the question of which layer `focus` belongs to.
            case writeSettled
            /// A write landed: the same restart every other landed write asks for (ADR-010),
            /// which the parent alone may start.
            case reReadRequested
            /// The new-side line the highlight should anchor the next read to, when the write
            /// landed on the file still selected — diff-owned, so the parent carries it over.
            case highlightAnchored(Int)
        }
    }

    @Dependency(\.reviewAdapter) var reviewAdapter
    private enum CancelID { case openingSession }

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .insertRequested(todo, hunkID, cursor):
                guard state.canOpenInsert(overHunk: hunkID), let path = state.selectedPath else { return .none }
                state.isOpeningSession = true
                return readSession(todo: todo, hunkID: hunkID, at: cursor, review: state.review, path: path)

            case let .fileInsertRequested(todo):
                guard state.prepareFileInsert(), let path = state.selectedPath else { return .none }
                state.isOpeningSession = true
                return readSession(todo: todo, hunkID: nil, at: nil, review: state.review, path: path)

            case let .sessionOpened(result, todo, hunkID, cursor, path):
                state.isOpeningSession = false
                guard state.selectedPath == path else { return .none }
                switch result {
                case let .success(content):
                    if let hunkID {
                        state.enterInsert(todo: todo, hunkID: hunkID, at: cursor, content: content)
                    } else {
                        state.enterFileInsert(todo: todo, content: content)
                    }
                    guard state.session != nil else { return .none }
                    return .send(.delegate(.entered))

                case let .failure(error):
                    // Clears whatever an earlier refused commit left behind: without this, a
                    // fresh read failure would show its own message beside a stale Copy from a
                    // rejection that has nothing to do with it.
                    state.rejectedBuffer = nil
                    state.editFailure = error.localizedDescription
                    return .none
                }

            case .openCancelled:
                guard state.isOpeningSession else { return .none }
                state.isOpeningSession = false
                return .cancel(id: CancelID.openingSession)

            case let .bufferChanged(text):
                state.updateBuffer(text)
                return .none

            case .commitRequested:
                guard let commit = state.commitBuffer() else { return .none }
                var effects: [Effect<Action>] = [.send(.delegate(.exited)), effect(for: commit, in: state.review)]
                if commit.needsReclamp {
                    effects.append(.send(.delegate(.writeSettled)))
                }
                return .merge(effects)

            case .discardRequested:
                guard state.discardBuffer() else { return .none }
                // Nothing was written, so nothing is coming to re-derive the highlight: the pin the
                // session held resolves here, exactly as a commit with nothing to write does.
                return .merge(.send(.delegate(.exited)), .send(.delegate(.writeSettled)))

            case .undoRequested:
                guard let undo = state.takeUndo() else { return .none }
                return write(undo, in: state.review, then: Action.undoApplied)

            case let .editApplied(.success(outcome)):
                return afterLanding(state.finishCommit(outcome))

            case let .editApplied(.failure(error)):
                state.rejectCommit(with: error)
                return .send(.delegate(.writeSettled))

            case .undoApplied(.success):
                return afterLanding(state.finishUndo())

            case let .undoApplied(.failure(error)):
                state.rejectUndo(with: error)
                return .none

            case .delegate:
                return .none
            }
        }
    }

    /// Every landed write restarts the read, and carries its own anchor over when it landed on
    /// the file still selected — the shape `editApplied` and `undoApplied` share.
    private func afterLanding(_ anchor: Int?) -> Effect<Action> {
        guard let anchor else { return .send(.delegate(.reReadRequested)) }
        return .merge(.send(.delegate(.reReadRequested)), .send(.delegate(.highlightAnchored(anchor))))
    }

    /// The round trip `insertRequested`/`fileInsertRequested` spend before a session can open
    /// (ADR-010): `i`/`t` no longer build one inside the reducer's own turn, because the buffer is
    /// the whole file now, read through the seam.
    private func readSession(
        todo: Bool,
        hunkID: DiffHunk.ID?,
        at cursor: DiffLine.ID?,
        review: ReviewRef,
        path: String
    ) -> Effect<Action> {
        .run { [reviewAdapter] send in
            let result = await Result { try await reviewAdapter.read(review, path) }
            await send(.sessionOpened(result, todo: todo, hunkID: hunkID, at: cursor, path: path))
        }
        .cancellable(id: CancelID.openingSession, cancelInFlight: true)
    }

    private func effect(for commit: EditorFeature.State.Commit, in review: ReviewRef) -> Effect<Action> {
        switch commit {
        case let .edit(edit):
            return write(edit, in: review, then: Action.editApplied)

        case .nothing:
            return .none
        }
    }

    private func write(
        _ edit: FileEdit,
        in review: ReviewRef,
        then answer: @escaping @Sendable (Result<WriteOutcome, any Error>) -> Action
    ) -> Effect<Action> {
        .run { [reviewAdapter] send in
            do {
                let outcome = try await reviewAdapter.write(review, .text(TextContribution(edit)))
                await send(answer(.success(outcome)))
            } catch {
                await send(answer(.failure(error)))
            }
        }
    }
}
