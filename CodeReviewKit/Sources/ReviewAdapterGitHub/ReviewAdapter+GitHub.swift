import Dependencies
import Foundation
import Models
import Synchronization

extension ReviewAdapter {
    /// The second implementation of the seam — a pull request in place of a working tree.
    ///
    /// Every closure resolves the locator and the credential first, so a URL that is not a pull
    /// request and a machine with no token both refuse before a request is made. Nothing above the
    /// seam changes: the review renders the same `ChangeSet`, the same marks and the same edits, and
    /// only the store behind them is another one (ADR-005).
    public static let gitHubPullRequest = Self(
        changedFiles: { review, context, range in
            try await GitHubPullRequest.changeSet(from: api(for: review), context: context, range: range)
        },
        changes: { review, context, range in
            // The transport is resolved per read rather than once here, so a subscription that began
            // without a credential recovers the moment one is saved — the failure element it carries
            // meanwhile is what the review shows (ADR-006).
            GitHubPullRequest.changes(context: context, range: range) { try api(for: review) }
        },
        setViewed: { review, target, viewed in
            try await GitHubPullRequest.setViewed(target, viewed, from: api(for: review))
        },
        show: { review, file, _ in
            // No credential resolved: opening the pull request's own diff page needs nothing this
            // app holds, and a missing token must not stand between a reviewer and their browser.
            guard case let .pullRequest(locator) = review else {
                throw ReviewError.unsupported(operation: "show", review: review)
            }
            @Dependency(\.webBrowser) var webBrowser
            webBrowser.open(locator.fileURL(for: file))
        },
        read: { review, _ in
            // Unreachable in practice: insert mode never opens over a pull request
            // , so nothing above the seam ever calls this here.
            throw ReviewError.unsupported(operation: "read", review: review)
        },
        write: { review, contribution in
            switch contribution {
            case let .text(text):
                // Refused without resolving a credential: there is nothing here to write to, so
                // a missing token is not what went wrong. Editor sessions never open
                // over a pull request — `insertRequested` routes `i`/`t` to the comment layer
                // there instead — so this is a backstop; one that silently posted a suggestion
                // would be worse than one that refuses.
                throw ReviewError.writeFailed(
                    path: text.path,
                    reason: "a pull request's files are the author's; a change is offered as a suggestion in a comment"
                )

            case let .remark(annotation):
                try await GitHubPullRequest.annotate(annotation, from: api(for: review))
                return .posted
            }
        },
        conclude: { review, verdict, message in
            try await GitHubPullRequest.submitReview(verdict, comment: message, from: api(for: review))
        }
    )

    /// The two refusals that come before any call: a `.workingTree` ref (routing makes this
    /// unreachable, ADR-005) and a host there is no credential for. The credential is read fresh
    /// per call, so a token saved mid-session is picked up by the next one without anything being
    /// rebuilt.
    private static func api(for review: ReviewRef) throws -> GitHubAPI {
        guard case let .pullRequest(locator) = review else {
            throw ReviewError.unsupported(operation: "pull request access", review: review)
        }
        @Dependency(\.gitHubTokenStore) var tokenStore
        guard let token = try tokenStore.read(), !token.isEmpty else {
            throw ReviewError.unauthorized(host: PullRequestLocator.host)
        }
        return GitHubAPI(locator: locator, token: token)
    }
}

/// The pull-request side of the seam, mirroring `LibGit2`: static functions over one transport, and
/// internal rather than private so every mapping below can be tested against a scripted `GitHubAPI`
/// — no network, no credential, no Keychain.
enum GitHubPullRequest {
    /// GitHub's own diff is fixed at three lines of context, so this is the one context that needs no
    /// blob at all.
    static let hostContext = DiffContext.lines(3)

    /// How many files are resolved at once. Chosen against GitHub's *secondary* rate limit — the
    /// one that answers a burst rather than a quota — which asks for no more than a handful of
    /// concurrent requests. Wide enough to turn minutes into seconds, narrow enough not to be
    /// mistaken for abuse.
    static let resolvingWidth = 8

    // MARK: - Reading the review

    static func changeSet(
        from api: GitHubAPI,
        context: DiffContext,
        range: DiffRange,
        overlay: MarkOverlay = .shared,
        cache: BlobCache = .shared
    ) async throws -> ChangeSet {
        let pullRequest = try await current(from: api)
        // Neither answer depends on the other, and over a large pull request both are several
        // round trips — serially that is one wait stacked on the other for nothing.
        async let listed = entries(from: api, for: pullRequest, range: range)
        // Asked for once per read rather than per file: it is the reviewer's own ticks, and a
        // hundred-file pull request is one query per hundred files either way.
        async let states = api.viewedStates()
        async let comments = threads(from: api)
        // Beside them rather than after: the card's facts must not add a round trip to a read the
        // reviewer is waiting on (ADR-006).
        async let described = signals(from: api)
        let (listing, viewedStates, reviewThreads) = try await (listed, states, comments)
        let signals = await described

        // Resolving a file can cost a blob download — one per file, once the reviewer has widened
        // the context past the three lines GitHub's own patch carries. Serially that is the whole
        // read: 619 files at a couple of hundred milliseconds each is minutes, where the same work
        // in flight together is seconds. Bounded, because the host answers a burst of hundreds
        // with its secondary rate limit, which would cost more than the wait it saved.
        var files = [ChangedFile?](repeating: nil, count: listing.entries.count)
        await withTaskGroup(of: (Int, ChangedFile).self) { group in
            var next = 0
            func addTask(_ index: Int) {
                let entry = listing.entries[index]
                group.addTask {
                    (index, await resolved(
                        changedFile(from: entry),
                        entry: entry,
                        from: api,
                        pullRequest: pullRequest,
                        oldSide: listing.oldSide,
                        context: context,
                        viewed: viewedStates[entry.filename],
                        overlay: overlay,
                        cache: cache
                    ))
                }
            }
            while next < listing.entries.count, next < Self.resolvingWidth {
                addTask(next)
                next += 1
            }
            for await (index, file) in group {
                files[index] = file
                if next < listing.entries.count {
                    addTask(next)
                    next += 1
                }
            }
        }
        // Sorted by path because that is the seam's contract, and GitHub's own order is neither
        // stable nor documented.
        return ChangeSet(
            files: files.compactMap(\.self).sorted { $0.path < $1.path },
            notice: admission(of: listing.notice, commentsFailed: reviewThreads == nil),
            threads: reviewThreads,
            // A signals read that failed leaves the facts REST answered and no signals at all —
            // absent is not empty (ADR-006).
            pullRequest: pullRequest.facts(signals: signals)
        )
    }

    /// Which of the two the one banner carries: a withheld file list outranks unreadable comments,
    /// and both outrank a fallback that shows *more* of the pull request.
    private static func admission(
        of listing: ChangeSet.Notice?,
        commentsFailed: Bool
    ) -> ChangeSet.Notice? {
        guard commentsFailed else { return listing }
        if case .truncated = listing { return listing }
        return .commentsUnavailable
    }

    /// Degraded rather than refused: the files that arrived are real. `nil` is that failure, and it
    /// reaches the review as `nil` — absent is not empty.
    private static func threads(from api: GitHubAPI) async -> [ReviewThread]? {
        try? await api.reviewThreads()
    }

    /// The same rule for the card's signals, a spent GraphQL window included: the diff is worth
    /// reading without them, and the card says *could not be read* rather than nothing (ADR-006).
    private static func signals(from api: GitHubAPI) async -> PullRequestFacts.Signals? {
        try? await api.signals()
    }

    /// Which files the range asks for, what the answer has to admit about itself, and the commit the
    /// old side of those patches is measured from.
    private struct Listing {
        var entries: [GitHubAPI.FileEntry]
        var notice: ChangeSet.Notice?
        /// A deleted file exists on the old side only, and under `.sinceLastReview` that side is the
        /// commit the comparison ran from — not the pull request's base, which the file may still
        /// exist at.
        var oldSide: String
    }

    private static func entries(
        from api: GitHubAPI,
        for pullRequest: GitHubAPI.PullRequest,
        range: DiffRange
    ) async throws -> Listing {
        func whole(_ fallback: ChangeSet.Notice?) async throws -> Listing {
            let entries = try await api.allFiles(upTo: pullRequest.changedFiles)
            // Truncation outranks the reason the whole pull request is being shown: one says the
            // baseline moved, the other says files are missing, and only the second one could let a
            // reviewer sign off on something they were never shown.
            return Listing(
                entries: entries,
                notice: truncation(of: entries.count, of: pullRequest) ?? fallback,
                oldSide: pullRequest.base.sha
            )
        }

        switch range {
        case .all:
            return try await whole(nil)

        case .sinceLastReview:
            guard let baseline = try await api.node().lastReviewedCommit else {
                return try await whole(.noReviewYet)
            }
            do {
                let comparison = try await api.comparison(base: baseline, head: pullRequest.head.sha)
                let entries = comparison.files ?? []
                // `compare` stops at 300 files and offers no next page, so a list of exactly that
                // length in a larger pull request is the cap rather than the answer.
                let notice = entries.count >= GitHubAPI.comparisonFileLimit
                    ? truncation(of: entries.count, of: pullRequest)
                    : nil
                return Listing(entries: entries, notice: notice, oldSide: baseline)
            } catch let error as ReviewError where isMissing(error) {
                // The commit the last review was left at is gone: a force-push, then garbage
                // collection. There is nothing to measure from, so the whole pull request it is.
                return try await whole(.incrementalUnavailable)
            }
        }
    }

    private static func truncation(of shown: Int, of pullRequest: GitHubAPI.PullRequest) -> ChangeSet.Notice? {
        shown < pullRequest.changedFiles ? .truncated(shown: shown, total: pullRequest.changedFiles) : nil
    }

    /// GitHub's file entry as the review's own value — the pure half of the mapping, and the reason
    /// `status`, the synthetic header and a withheld patch are all unit-testable.
    static func changedFile(from entry: GitHubAPI.FileEntry) -> ChangedFile {
        let source = entry.previousFilename
        let change: FileChange = switch entry.status {
        case "added": .added
        case "removed": .deleted
        case "renamed": source.map { .renamed(from: $0) } ?? .modified
        case "copied": source.map { .copied(from: $0) } ?? .modified

        // `modified`, `changed`, `unchanged` and whatever GitHub adds next all read as "the content
        // moved", which is what the review shows anyway.
        default: .modified
        }

        guard let patch = entry.patch else {
            switch change {
            case .renamed, .copied:
                // A move the host sent no patch for moved and changed nothing, which is what a
                // working tree's rename renders as — not the same claim as a patch it withheld.
                return ChangedFile(path: entry.filename, change: change, diff: .text([]))

            default:
                // Binary or too large to send, and the API does not say which — a claim about the
                // answer rather than about the file.
                return ChangedFile(path: entry.filename, change: change, diff: .unavailable)
            }
        }
        return ChangedFile(
            path: entry.filename,
            change: change,
            diff: UnifiedDiff.combine(UnifiedDiff.parse(header(of: entry) + patch))
        )
    }

    /// The `diff --git` line the REST patch does not carry: it starts at `@@`, and without a section
    /// header the parser finds no section at all — the file would render as changing nothing. The old
    /// side is the path the file came from, so a rename is framed by the two paths git itself prints.
    static func header(of entry: GitHubAPI.FileEntry) -> String {
        "diff --git a/\(entry.previousFilename ?? entry.filename) b/\(entry.filename)\n"
    }

    /// The two things only the host can answer: how wide the diff should be, and what is already
    /// ticked.
    private static func resolved(
        _ file: ChangedFile,
        entry: GitHubAPI.FileEntry,
        from api: GitHubAPI,
        pullRequest: GitHubAPI.PullRequest,
        oldSide: String,
        context: DiffContext,
        viewed: GitHubAPI.ViewedState?,
        overlay: MarkOverlay,
        cache: BlobCache
    ) async -> ChangedFile {
        var file = file
        if context != hostContext, case let .text(hunks) = file.diff, !hunks.isEmpty {
            // A deleted file has no head content to splice from; the old side of the patch it came
            // with is the side it still exists on — the pull request's base, or the last-reviewed
            // commit the incremental comparison ran from.
            let isDeletion = file.change == .deleted
            let reference = isDeletion ? oldSide : pullRequest.head.sha
            // Degraded rather than refused: a blob that is too large, gone or unreadable costs the
            // wider context, where throwing would cost the whole review.
            if let blob = try? await blob(of: entry, at: reference, from: api, cache: cache) {
                file = ChangedFile(
                    path: file.path,
                    change: file.change,
                    diff: .text(
                        HunkWidener.widened(hunks, in: blob, context: context.lines, indexing: isDeletion ? .old : .new)
                    ),
                    isViewed: file.isViewed
                )
            }
        }

        switch viewed {
        case .viewed:
            file.setViewed(true)

        // `DISMISSED` dates the tick, not this session's marks, so it answers here (ADR-009).
        case .dismissed, .unviewed, nil:
            let marks = await overlay.marks(
                of: file.path,
                in: api.locator.webURL,
                at: pullRequest.head.sha,
                resolution: MarkOverlay.Resolution(of: file)
            )
            // The overlay holds the file whole while GitHub holds it unviewed: the tick was taken off
            // on github.com, and the server's word outranks a session's — the overlay only ever adds
            // detail to what the store says (ADR-009). A *partial* set with the same answer is
            // the in-app unmark-part-of-a-file state, which is what the overlay is for.
            if covers(marks, changeLines(of: file)) {
                await overlay.clear(file.path, in: api.locator.webURL)
            } else {
                for (hunk, lines) in marks {
                    file.setViewed(true, ofLines: lines, inHunk: hunk)
                }
            }
        }
        return file
    }

    // MARK: - Watching the review

    /// Long enough that a force-push and a comment landing together cost one read, short enough that
    /// a reviewer waiting for CI sees the new commit without reopening anything.
    static let pollInterval = Duration.seconds(15)
    /// A poll already coalesces by itself; this only keeps a poll and a context change landing
    /// together from costing two reads.
    private static let coalescingWindow = Duration.milliseconds(200)
    /// Where the host did not say when its window reopens.
    private static let rateLimitBackoff = Duration.seconds(60)

    static func changes(
        context: DiffContext,
        range: DiffRange,
        overlay: MarkOverlay = .shared,
        cache: BlobCache = .shared,
        api resolve: @escaping @Sendable () throws -> GitHubAPI
    ) -> AsyncStream<Result<ChangeSet, any Error>> {
        let trigger = ChangeTrigger()
        // A poll cannot yield into the stream itself — the shared core owns the continuation — so the
        // failure it saw is left here and thrown by the next read. Which is also what dedups it: the
        // core drops a failure whose message it just handed on (ADR-006).
        let pollFailure = PollFailure()
        // A `.workingTree` ref reaching this adapter — routing makes it unreachable, ADR-005 — is
        // the one case with nothing to poll for: `api(for:)` refuses with `.unsupported` before a
        // request is made, and a poll would only wake every fifteen seconds to repeat that refusal.
        // Anything else — a missing token above all — can become resolvable while the review is
        // open, and is polled for exactly so that it can.
        let polling = isAddressable(resolve)
            ? Task { await poll(resolve, trigger: trigger, failure: pollFailure) }
            : nil

        return ChangeStream.changes(
            on: trigger,
            debounce: coalescingWindow,
            teardown: { polling?.cancel() },
            reading: {
                if let pending = pollFailure.take() {
                    throw pending
                }
                return try await changeSet(
                    from: resolve(),
                    context: context,
                    range: range,
                    overlay: overlay,
                    cache: cache
                )
            }
        )
    }

    private static func isAddressable(_ resolve: @Sendable () throws -> GitHubAPI) -> Bool {
        do {
            _ = try resolve()
            return true
        } catch let error as ReviewError {
            guard case .unsupported = error else { return true }
            return false
        } catch {
            return true
        }
    }

    /// `GET /pulls/{n}` with the ETag of the last answer, and the signals beside it. A 304 costs no
    /// rate limit at all, which is what makes a fifteen-second poll affordable; a 200 means
    /// something about the pull request moved, and the shared core decides whether the re-read is
    /// worth an emission.
    ///
    /// The signals are asked for every cycle because they have no ETag: an approval landing or CI
    /// going green moves nothing `GET pulls/{n}` can see, and a review showing "approved · CI green"
    /// that stopped being true a quarter of an hour ago is worse than one showing nothing (ADR-006).
    private static func poll(
        _ resolve: @escaping @Sendable () throws -> GitHubAPI,
        trigger: ChangeTrigger,
        failure: PollFailure
    ) async {
        @Dependency(\.continuousClock) var clock
        var etag: String?
        // What the last cycle saw, which is the only thing this cycle's signals can be measured
        // against. Kept across a refusal: the read that recovers compares against the last truth.
        var seen: PullRequestFacts.Signals?

        while !Task.isCancelled {
            do {
                try await clock.sleep(for: pollInterval)
                let api = try resolve()
                let answer = try await api.pullRequest(ifNoneMatch: etag)
                etag = answer.etag ?? etag
                let latest = try await polledSignals(from: api)
                let moved = latest != nil && latest != seen
                seen = latest ?? seen
                guard answer.pullRequest != nil || moved else { continue }
                trigger.fire()
            } catch is CancellationError {
                return
            } catch {
                let refusal = error as? ReviewError ?? .network(reason: error.localizedDescription)
                failure.record(refusal)
                trigger.fire()
                // Dropped rather than kept: a failure element is only superseded by the next
                // emission, and over a pull request nobody is touching the next poll would answer
                // 304 for as long as the review stays open — the recovery ADR-006 promises would
                // wait for a push. Without the ETag the poll after a recovery is a full 200 again.
                etag = nil
                guard case let .rateLimited(resumesAt) = refusal else { continue }
                // Polling into a spent window would only spend the next one too.
                let wait = resumesAt.map { Duration.seconds(max(0, $0.timeIntervalSinceNow)) } ?? rateLimitBackoff
                try? await clock.sleep(for: min(wait, .seconds(3_600)))
            }
        }
    }

    /// The read's rule with one exception, which is why the poll does not simply call it: a spent
    /// window has to reach the loop's backoff, or the next cycle would spend the window after it.
    private static func polledSignals(from api: GitHubAPI) async throws -> PullRequestFacts.Signals? {
        do {
            return try await api.signals()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ReviewError {
            guard case .rateLimited = error else { return nil }
            throw error
        } catch {
            return nil
        }
    }

    // MARK: - Marks (ADR-009)

    static func setViewed(
        _ target: MarkTarget,
        _ viewed: Bool,
        from api: GitHubAPI,
        overlay: MarkOverlay = .shared
    ) async throws {
        let pullRequest = try await current(from: api)
        let file = target.file
        let review = api.locator.webURL
        let head = pullRequest.head.sha
        let resolution = MarkOverlay.Resolution(of: file)
        let whole = changeLines(of: file)

        @discardableResult
        func record(_ marks: [DiffHunk.ID: Set<DiffLine.ID>]) async -> [DiffHunk.ID: Set<DiffLine.ID>] {
            await overlay.record(marks, of: file.path, in: review, at: head, resolution: resolution)
        }

        func flipWholeFile(_ viewed: Bool, crediting marks: [DiffHunk.ID: Set<DiffLine.ID>]) async throws {
            let previous = await record(marks)
            try await flip(viewed, path: file.path, pullRequest: pullRequest, from: api) {
                await record(previous)
            }
        }

        // A file with nothing to address — a binary blob, a withheld patch, an edit-less rename — is
        // one unit, and the file flag is the mark (ADR-009). A whole-file mark is the same call by
        // intent.
        if whole.isEmpty || target.isWholeFile {
            try await flipWholeFile(viewed, crediting: viewed ? whole : [:])
            return
        }

        // Unticking part of a file GitHub holds as viewed keeps the credit for the rest: the reviewer
        // did look at it, and the overlay is where that survives the unmark.
        var marks = !viewed && file.isViewed
            ? whole
            : await overlay.marks(of: file.path, in: review, at: head, resolution: resolution)
        for (hunk, lines) in changeLines(of: target) {
            var credited = marks[hunk] ?? []
            if viewed {
                credited.formUnion(lines)
            } else {
                credited.subtract(lines)
            }
            marks[hunk] = credited
        }
        let previous = await record(marks)

        // The file flips when its last change line is credited, and unflips the moment any part of it
        // is taken back. Never rounded up, always rounded down — a file ticked because the reviewer
        // read two of its lines would over-report review coverage, which is the one failure this app
        // cannot have (ADR-009).
        let flips = viewed ? covers(marks, whole) : file.isViewed
        guard flips else { return }
        try await flip(viewed, path: file.path, pullRequest: pullRequest, from: api) {
            await record(previous)
        }
    }

    /// Which change lines a mark covers, by hunk — the atom the overlay records, since a mark reaches
    /// as far down as one line (ADR-009, ADR-009). Bounds-guarded rather than trusting the target: a
    /// reshape between the press and this call must not credit lines nobody read.
    private static func changeLines(of target: MarkTarget) -> [DiffHunk.ID: Set<DiffLine.ID>] {
        switch target {
        case let .hunk(_, hunk):
            return [hunk.id: Set(hunk.changeLineIDs)]

        case let .run(_, hunk, run):
            guard hunk.changeRuns.indices.contains(run) else { return [:] }
            return [hunk.id: Set(hunk.changeLineIDs(in: hunk.changeRuns[run]))]

        case let .lines(_, hunk, ids):
            return [hunk.id: ids.intersection(hunk.changeLineIDs)]

        case let .file(file):
            return changeLines(of: file)
        }
    }

    /// Every change line the file has, which is what "the whole file" means to the overlay.
    private static func changeLines(of file: ChangedFile) -> [DiffHunk.ID: Set<DiffLine.ID>] {
        var lines: [DiffHunk.ID: Set<DiffLine.ID>] = [:]
        for hunk in file.hunks where !hunk.changeLineIDs.isEmpty {
            lines[hunk.id] = Set(hunk.changeLineIDs)
        }
        return lines
    }

    /// Whether `marks` credits every line `whole` names — the test GitHub's own file flag turns on.
    private static func covers(
        _ marks: [DiffHunk.ID: Set<DiffLine.ID>],
        _ whole: [DiffHunk.ID: Set<DiffLine.ID>]
    ) -> Bool {
        guard !whole.isEmpty else { return false }
        return whole.allSatisfy { marks[$0.key]?.isSuperset(of: $0.value) == true }
    }

    /// The mutation, and the rollback that has to happen if it is refused: the checkbox must not
    /// claim what GitHub does not hold (ADR-009).
    private static func flip(
        _ viewed: Bool,
        path: String,
        pullRequest: GitHubAPI.PullRequest,
        from api: GitHubAPI,
        rollingBackWith rollback: () async -> Void
    ) async throws {
        do {
            try await api.setFileViewed(viewed, path: path, pullRequest: pullRequest.nodeID)
        } catch is CancellationError {
            await rollback()
            throw CancellationError()
        } catch {
            await rollback()
            throw ReviewError.markRefused(path: path, reason: reason(of: error))
        }
    }

    /// The reviewer's lines as a fenced block: `suggestion` for one GitHub can apply, plain for the
    /// file-level fallback.
    ///
    /// The fence is one backtick longer than the longest run the content itself holds, three at the
    /// least — content that contains a fence would otherwise close the block early, and what GitHub
    /// then applied would be corrupted. Empty content stays an empty block, which is GitHub's delete
    /// form; a block holding one blank line applies as "replace this with a blank line".
    static func fenced(_ lines: [String], as info: String = "") -> String {
        let fence = String(repeating: "`", count: max(3, longestBacktickRun(in: lines) + 1))
        guard !lines.isEmpty else { return "\(fence)\(info)\n\(fence)" }
        return "\(fence)\(info)\n\(lines.joined(separator: "\n"))\n\(fence)"
    }

    private static func longestBacktickRun(in lines: [String]) -> Int {
        var longest = 0
        for line in lines {
            var run = 0
            for character in line {
                run = character == "`" ? run + 1 : 0
                longest = max(longest, run)
            }
        }
        return longest
    }

    /// Which new-side lines a comment can be anchored to: the ones GitHub's *own* patch contains,
    /// never the ones this app widened it to. A thread outside them is refused by the API, which is
    /// why the fallback exists at all.
    static func anchorableLines(of entry: GitHubAPI.FileEntry) -> Set<Int> {
        guard case let .text(hunks) = changedFile(from: entry).diff else { return [] }
        return Set(hunks.flatMap { $0.lines.compactMap(\.newNumber) })
    }

    /// The edit's precondition, one store further out (ADR-010): the pull request's head is what
    /// the suggestion was typed against, and one whose lines have moved since is stale rather than
    /// something to guess at. The trailing newline is not part of it — a suggestion writes no bytes.
    static func verify(_ suggestion: Annotation.Suggestion, of path: String, against blob: BlobText) throws {
        let start = suggestion.lines.lowerBound - 1
        let end = suggestion.lines.upperBound - 1
        guard start >= 0, start <= end, end <= blob.lines.count,
              Array(blob.lines[start..<end]) == suggestion.original
        else {
            throw ReviewError.editConflicted(path: path)
        }
    }

    // MARK: - The one sink: a comment, its suggestion and its reply (ADR-010)

    static func annotate(_ note: Annotation, from api: GitHubAPI) async throws {
        let review = try await pendingReview(from: api)
        if case let .reply(threadID) = note.target {
            // A reply is addressed to the thread and to nothing in the diff, so none of the
            // anchoring below applies to it.
            try await api.replyToThread(review: review, thread: threadID, body: note.text)
            return
        }
        if case .wholeFile = note.target {
            // `line: nil` is what makes it the host's `FILE` subject, and the prose goes as it was
            // typed: the "Line N:" heading below belongs to a comment that *wanted* a line.
            try await api.addThread(review: review, path: note.path, body: note.text, line: nil)
            return
        }
        guard case let .newThread(line) = note.target else { return }

        let pullRequest = try await current(from: api)
        let entry = try await entry(of: note.path, from: api, upTo: pullRequest.changedFiles)
        let span = try span(of: note, at: line)
        if let suggestion = note.suggestion {
            guard let entry else {
                // The file has left the pull request, which is the same thing a stale suggestion
                // is: the head moved under the reviewer (ADR-010).
                throw ReviewError.editConflicted(path: note.path)
            }
            let head = try await blob(of: entry, at: pullRequest.head.sha, from: api)
            try verify(suggestion, of: note.path, against: head)
        }

        if let entry, anchorableLines(of: entry).isSuperset(of: Set(span)) {
            do {
                try await api.addThread(
                    review: review,
                    path: note.path,
                    body: anchoredBody(of: note),
                    line: span.upperBound,
                    startLine: span.lowerBound
                )
                return
            } catch let error as ReviewError where isRefusal(error) {
                // GitHub decides what its own diff contains, and it has the last word: the comment
                // falls back rather than failing, because a reviewer's work must never be dropped.
            }
        }

        // A comment the reviewer typed lands somewhere visible or the call fails — never nowhere.
        try await api.addThread(review: review, path: note.path, body: fileLevelBody(of: note, over: span), line: nil)
    }

    /// Which lines the comment addresses: its suggestion's, else the line it hangs on. A suggestion
    /// over *no* lines is one the composer cannot produce — it always seeds a hunk's whole new side —
    /// so it is refused rather than turned into a range that would trap.
    private static func span(of note: Annotation, at line: Int) throws -> ClosedRange<Int> {
        guard let suggestion = note.suggestion else { return line...line }
        guard suggestion.lines.lowerBound < suggestion.lines.upperBound else {
            throw ReviewError.editConflicted(path: note.path)
        }
        return suggestion.lines.lowerBound...(suggestion.lines.upperBound - 1)
    }

    /// The prose, with GitHub's applicable block under it where there is a suggestion.
    private static func anchoredBody(of note: Annotation) -> String {
        guard let suggestion = note.suggestion else { return note.text }
        let block = fenced(suggestion.replacement, as: "suggestion")
        return note.text.isEmpty ? block : "\(note.text)\n\n\(block)"
    }

    /// The same comment where no line of the host's diff can hold it: the lines are named in the
    /// prose, and the replacement is a plain block — a `suggestion` fence at file level is one
    /// GitHub cannot apply.
    private static func fileLevelBody(of note: Annotation, over span: ClosedRange<Int>) -> String {
        let heading = span.lowerBound == span.upperBound
            ? "Line \(span.lowerBound):"
            : "Lines \(span.lowerBound)–\(span.upperBound):"
        let body = note.suggestion.map { suggestion in
            note.text.isEmpty ? fenced(suggestion.replacement) : "\(note.text)\n\n\(fenced(suggestion.replacement))"
        } ?? note.text
        return "\(heading)\n\n\(body)"
    }

    // MARK: - Ending the review

    static func submitReview(_ verdict: ReviewVerdict, comment: String, from api: GitHubAPI) async throws {
        // No pending review is an ordinary case: a verdict with no comments at all is still a review,
        // so one is created for it and submitted in the same breath.
        try await api.submit(review: pendingReview(from: api), event: event(of: verdict), body: comment)
    }

    /// GraphQL's `PullRequestReviewEvent`. Spelled out rather than derived from the case name so a
    /// rename above the seam cannot silently change what is submitted.
    private static func event(of verdict: ReviewVerdict) -> String {
        switch verdict {
        case .approve: "APPROVE"
        case .requestChanges: "REQUEST_CHANGES"
        case .comment: "COMMENT"
        }
    }

    // MARK: - Shared pieces

    private static func current(from api: GitHubAPI) async throws -> GitHubAPI.PullRequest {
        guard let pullRequest = try await api.pullRequest().pullRequest else {
            // Only an ETag request can answer 304, and this one carries none.
            throw ReviewError.unreadableDiff(reason: "the host answered the pull request with nothing")
        }
        return pullRequest
    }

    /// The viewer's unpublished review, or a new one. Everything this app writes lands in it, which is
    /// what makes a draft survive quitting the app: it is GitHub's own state, not this app's.
    private static func pendingReview(from api: GitHubAPI) async throws -> String {
        let node = try await api.node()
        if let pending = node.pendingReviewID { return pending }
        return try await api.createPendingReview(pullRequest: node.id)
    }

    private static func entry(
        of path: String,
        from api: GitHubAPI,
        upTo total: Int
    ) async throws -> GitHubAPI.FileEntry? {
        for page in 1...GitHubAPI.pageLimit {
            let entries = try await api.files(page: page)
            if let match = entries.first(where: { $0.filename == path }) { return match }
            if entries.count < GitHubAPI.pageSize || page * GitHubAPI.pageSize >= total { return nil }
        }
        return nil
    }

    /// The content a widened hunk and an edit's precondition are read from, cached by the object it
    /// was read at rather than by the path alone.
    private static func blob(
        of entry: GitHubAPI.FileEntry,
        at reference: String,
        from api: GitHubAPI,
        cache: BlobCache = .shared
    ) async throws -> BlobText {
        try await cache.text(of: entry.filename, at: reference) {
            try await api.blob(path: entry.filename, at: reference, blob: entry.sha)
        }
    }

    /// A refusal about the request itself, which is the kind a fallback can answer. A missing
    /// credential or a spent window would fail the same way a second time, and retrying would only
    /// cost another call.
    private static func isRefusal(_ error: ReviewError) -> Bool {
        guard case .commandFailed = error else { return false }
        return true
    }

    private static func isMissing(_ error: ReviewError) -> Bool {
        guard case let .commandFailed(_, status, _) = error else { return false }
        return status == 404
    }

    /// What a poll saw, waiting for the read that follows it. A reference type because the poll task
    /// and the read closure are two escaping contexts sharing one slot, and the lock because they run
    /// on different tasks.
    private final class PollFailure: Sendable {
        private let failure = Mutex<ReviewError?>(nil)

        func record(_ error: ReviewError) {
            failure.withLock { $0 = error }
        }

        /// Read once and cleared, so a refusal that has been handed on is not thrown again by the
        /// next ordinary re-read.
        func take() -> ReviewError? {
            failure.withLock { failure in
                defer { failure = nil }
                return failure
            }
        }
    }

    /// The host's own words where there are any: "No commit found for SHA" or "You can not approve
    /// your own pull request" says far more about a refusal than a re-worded version would.
    private static func reason(of error: any Error) -> String {
        guard let refusal = error as? ReviewError,
              case let .commandFailed(_, status, message) = refusal
        else { return error.localizedDescription }
        return message.isEmpty ? "the host refused with status \(status)." : message
    }
}
