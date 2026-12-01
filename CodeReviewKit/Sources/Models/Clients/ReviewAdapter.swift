import Dependencies
import DependenciesMacros
import Foundation

@DependencyClient
public struct ReviewAdapter: Sendable {
    /// Every file that differs from the base, sorted by path so the order is stable across
    /// calls and machines. Each file — and each of its hunks — carries whether it is viewed,
    /// because the derivation reads the index and nothing above this seam may (ADR-009).
    ///
    /// `review` addresses what changed against, so every endpoint takes it first (ADR-005):
    /// `.workingTree` and `.pullRequest` name the two shapes an implementation may see, and a
    /// reducer never inspects which one it is holding. `context` is part of the request rather
    /// than something the caller widens afterwards: how much unchanged code surrounds a change
    /// is the diff's to decide, and only the implementation knows how to ask for more.
    /// `range` is part of it for the same reason: which commits a review measures
    /// against is the implementation's to resolve, and a working tree has only one answer.
    ///
    /// The answer is a `ChangeSet` rather than the files alone because a host can withhold part
    /// of the list, and a review that showed a truncated list without saying so would be lying
    /// about what was reviewed.
    public var changedFiles: @Sendable (
        _ review: ReviewRef,
        _ context: DiffContext,
        _ range: DiffRange
    ) async throws -> ChangeSet

    /// The same answer, and again whenever it differs: the current state arrives
    /// immediately, every later element is a state that is genuinely not the previous
    /// one (ADR-006). Watching, coalescing and deduplication all happen below this
    /// seam, so nothing above it touches the file system.
    ///
    /// The element is a `Result` rather than a throwing sequence because a failure must
    /// not end the subscription — git is legitimately unreadable while it holds the
    /// index, and the review has to survive that and recover on the next element
    /// (ADR-006).
    ///
    /// `@DependencyClient` can synthesize an unimplemented endpoint only where it can
    /// invent the return — by throwing, as on `changedFiles`, or by returning `Void`.
    /// This one does neither, so the value an unimplemented call hands back has to be
    /// written out; the report itself is still the macro's, prepended to the closure.
    public var changes: @Sendable (
        _ review: ReviewRef,
        _ context: DiffContext,
        _ range: DiffRange
    ) -> AsyncStream<Result<ChangeSet, any Error>> = { _, _, _ in
        .finished
    }

    /// Records the reviewer's judgment wherever the changes under review keep it — the index for
    /// `.libGit2` (ADR-009), a pull request's Viewed checkbox for the GitHub implementation this
    /// endpoint is shaped for. The vocabulary is *viewed* and not *staged* precisely so both can
    /// back the same call (ADR-005).
    ///
    /// Throwing is the contract that keeps a checkbox from claiming what the store does not
    /// hold: a refused write leaves the mark unflipped (ADR-009).
    public var setViewed: @Sendable (
        _ review: ReviewRef,
        _ target: MarkTarget,
        _ viewed: Bool
    ) async throws -> Void

    /// The one key that leaves the review: Xcode over a working tree, the pull request's own diff
    /// in the browser over one. No Xcode on this machine is swallowed rather than
    /// thrown, because that affordance is meant to do less, silently — a mismatched ref reaching
    /// the wrong adapter still throws its `.unsupported` backstop.
    public var show: @Sendable (
        _ review: ReviewRef,
        _ file: String,
        _ line: Int?
    ) async throws -> Void

    /// The file as it stands, for the editing session that holds the whole file rather than a
    /// hunk's slice (ADR-010). Lines rather than bytes: what the reviewer types is text, and the
    /// write's own precondition is what keeps the bytes honest.
    public var read: @Sendable (_ review: ReviewRef, _ file: String) async throws -> FileText

    /// A contribution to the review — file content over a working tree, a comment over a pull
    /// request — through the one write both share the shape of (ADR-005). The answer says
    /// what actually happened: `.written(inverse:)` is something to undo, `.posted` is not.
    public var write: @Sendable (
        _ review: ReviewRef,
        _ contribution: Contribution
    ) async throws -> WriteOutcome

    /// Ends the review with a verdict and the text that goes with it — a working tree's commit
    /// message, a pull request's review comment. Offered only where `review.availableVerdicts`
    /// names one.
    public var conclude: @Sendable (
        _ review: ReviewRef,
        _ verdict: ReviewVerdict,
        _ message: String
    ) async throws -> Void
}

/// What a reviewer contributes to the review under way — a change to file content, or a remark
/// about it — through the one endpoint both share (ADR-005).
public enum Contribution: Equatable, Sendable {
    case text(TextContribution)
    case remark(Annotation)
}

/// The neutral material of an editor session: a byte-precondition splice, without the vocabulary
/// (`FileEdit`) that also names what a local write undoes. What `write` is handed; what a working
/// tree turns into a splice and a pull request turns into a suggestion comment.
public struct TextContribution: Equatable, Sendable {
    public let path: String
    public let lines: Range<Int>
    public let replacement: [String]
    public let expecting: [String]
    public let hasTrailingNewline: Bool

    public init(
        path: String,
        lines: Range<Int>,
        replacement: [String],
        expecting: [String],
        hasTrailingNewline: Bool
    ) {
        self.path = path
        self.lines = lines
        self.replacement = replacement
        self.expecting = expecting
        self.hasTrailingNewline = hasTrailingNewline
    }
}

extension TextContribution {
    /// The shape `EditorFeature` already holds a commit or an undo in.
    public init(_ edit: FileEdit) {
        self.init(
            path: edit.path,
            lines: edit.lines,
            replacement: edit.replacement,
            expecting: edit.expecting,
            hasTrailingNewline: edit.hasTrailingNewline
        )
    }
}

/// What `write` actually did. `.written(inverse:)` is something to undo — one level, no redo
/// (ADR-010); `.posted` is not, because retracting a pending comment is GitHub's own affordance.
public enum WriteOutcome: Equatable, Sendable {
    case written(inverse: FileEdit)
    case posted
}

/// A file's current content, as the editing session opens it.
public struct FileText: Equatable, Sendable {
    public let lines: [String]
    /// Whether the file ends in a newline — the flag the whole-file replacement would
    /// otherwise add or drop (ADR-010).
    public let hasTrailingNewline: Bool

    public init(lines: [String], hasTrailingNewline: Bool) {
        self.lines = lines
        self.hasTrailingNewline = hasTrailingNewline
    }
}

extension ReviewAdapter: TestDependencyKey {
    public static let testValue = Self()
}

extension DependencyValues {
    public var reviewAdapter: ReviewAdapter {
        get { self[ReviewAdapter.self] }
        set { self[ReviewAdapter.self] = newValue }
    }
}

/// What one `Space` addresses. A hunk carries its file because a mark needs both — the path to
/// address and the region to write (ADR-009).
public enum MarkTarget: Equatable, Sendable {
    case hunk(ChangedFile, DiffHunk)
    /// One change run of a hunk, by its position in `changeRuns` — the atom a sub-hunk's
    /// `Space` addresses (ADR-009).
    case run(ChangedFile, DiffHunk, Int)
    /// A selection of a hunk's change lines, by their ids — what the line layer's `Space`
    /// addresses (ADR-009).
    case lines(ChangedFile, DiffHunk, Set<Int>)
    case file(ChangedFile)

    public var file: ChangedFile {
        switch self {
        case let .hunk(file, _), let .run(file, _, _), let .lines(file, _, _), let .file(file): file
        }
    }

    public var path: String { file.path }

    /// Whether the mark is about the file rather than something inside it. A store that can only
    /// hold files — GitHub's Viewed checkbox — has to tell the two apart, because rounding a
    /// finer mark up to this one ticks a file the reviewer has read part of (ADR-009).
    public var isWholeFile: Bool {
        guard case .file = self else { return false }
        return true
    }

    /// What two presses have to agree on to be the same mark: the path, and the hunk within it.
    /// Two hunks of one file are different marks, which is what lets a reviewer mark them in quick
    /// succession while a second press on the *same* one is a double-toggle to swallow.
    /// Two runs of one hunk are different marks for the same reason.
    public var key: String {
        switch self {
        case let .hunk(file, hunk): "\(file.path)#\(hunk.id)"
        case let .run(file, hunk, run): "\(file.path)#\(hunk.id)#\(run)"
        case let .lines(file, hunk, ids): "\(file.path)#\(hunk.id)#lines:\(ids.sorted().map(String.init).joined(separator: ","))"
        case let .file(file): file.path
        }
    }

    /// Whether the file's *own* mark is still on its way to the store. A hunk's wait belongs to the
    /// hunk's row: borrowed here it moved the file's checkbox for a mark that leaves it where it stood.
    package static func isInFlight(_ marks: Set<String>, forFile path: String) -> Bool {
        marks.contains(path)
    }

    package static func isInFlight(_ marks: Set<String>, forHunk hunk: DiffHunk.ID, of path: String) -> Bool {
        marks.contains { $0 == "\(path)#\(hunk)" || $0.hasPrefix("\(path)#\(hunk)#") }
    }

    /// A sub-hunk's own wait (ADR-009): the whole hunk's mark and *this* run's, and
    /// deliberately not a sibling's — a seam that spun while the run below it was marked would
    /// claim a wait it is not in.
    package static func isInFlight(_ marks: Set<String>, forRun run: Int, ofHunk hunk: DiffHunk.ID, of path: String) -> Bool {
        marks.contains { $0 == "\(path)#\(hunk)" || $0 == "\(path)#\(hunk)#\(run)" }
    }
}

public enum ReviewError: Error, Equatable, LocalizedError {
    case notARepository(path: String)
    case commandFailed(command: String, status: Int32, message: String)
    /// git produced output this app could not line up with what it asked for. Loud on
    /// purpose: silently dropping a file would hide a change from the review.
    case unreadableDiff(reason: String)
    /// The bytes on disk no longer match the edit's precondition — something else wrote
    /// the region first, and the edit is stale (ADR-010).
    case editConflicted(path: String)
    /// The region's bytes cannot be reproduced from the diff's display text (legacy
    /// encoding, clean filters). Such a file is read-only in v1: refused, never corrupted.
    case editUnrepresentable(path: String)
    /// No session was ever opened: the file has nothing a reviewer can type into. Said rather than
    /// swallowed, because the hint bar offers the key on every file row (ADR-007, ADR-010).
    case editRefused(path: String, reason: String)
    case writeFailed(path: String, reason: String)
    /// The mark could not be recorded — an unmerged path, a held `index.lock`, a repository
    /// that vanished. The checkbox stays where it was (ADR-009).
    case markRefused(path: String, reason: String)
    /// Opened as a pull request, and it is not one: only a `github.com` pull request URL
    /// addresses a review that is not a working tree.
    case notAPullRequest(url: String)
    /// No usable credential for the host, or the host would not take the one there was.
    case unauthorized(host: String)
    /// The host is refusing calls until its window resets. `resumesAt` is absent when it did not
    /// say when that is.
    case rateLimited(resumesAt: Date?)
    /// The host could not be reached at all — offline, DNS, a dropped connection.
    case network(reason: String)
    /// An endpoint reached the adapter that cannot serve it: a `.pullRequest` ref at the local
    /// adapter, a `.workingTree` one at the GitHub adapter. Routing makes this unreachable in
    /// practice — a backstop, not a real path (ADR-005).
    case unsupported(operation: String, review: ReviewRef)
    /// A working-tree conclude refused: an empty index, a conflicted path, an empty message, or
    /// no identity to commit as. The last one names Settings, the one place to fix it.
    case concludeRefused(reason: String)
    /// The app's own bundle is missing something it ships with — a packaging defect, never
    /// anything the reviewer did.
    case bundleResourceMissing(name: String)

    public var errorDescription: String? {
        switch self {
        case let .notARepository(path):
            "‘\(path)’ is not a git repository."

        case let .commandFailed(command, status, message):
            message.isEmpty
                ? "`\(command)` failed with status \(status)."
                : "`\(command)` failed with status \(status): \(message)"

        case let .unreadableDiff(reason):
            "The diff could not be read: \(reason)"

        case let .editConflicted(path):
            "‘\(path)’ changed while it was being edited; nothing was written."

        case let .editUnrepresentable(path):
            "‘\(path)’ cannot be edited here: its content on disk does not match what the diff can display."

        case let .editRefused(path, reason):
            "‘\(path)’ cannot be edited here: \(reason)"

        case let .writeFailed(path, reason):
            "The edit to ‘\(path)’ could not be written: \(reason)"

        // Wording provisional: the staging-failure phrasing is still an open question.
        case let .markRefused(path, reason):
            "‘\(path)’ could not be marked: \(reason)"

        case let .notAPullRequest(url):
            "‘\(url)’ is not a pull request URL. One looks like https://github.com/owner/name/pull/1."

        case let .unauthorized(host):
            "\(host) refused the request: there is no usable token for it."

        case let .rateLimited(resumesAt):
            resumesAt.map {
                "The host's rate limit is reached; it resumes at \($0.formatted(date: .omitted, time: .shortened))."
            } ?? "The host's rate limit is reached."

        case let .network(reason):
            "The host could not be reached: \(reason)"

        case let .unsupported(operation, review):
            "‘\(operation)’ is not supported for \(review.isPullRequest ? "a pull request" : "a local repository")."

        case let .concludeRefused(reason):
            "This review could not be concluded: \(reason)"

        case let .bundleResourceMissing(name):
            "‘\(name)’ is missing from the app bundle."
        }
    }
}
