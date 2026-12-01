import Foundation
import Models

/// One path's three versions — `HEAD`, the index, the worktree — reduced to what a mark needs.
///
/// Named for what it describes rather than for how it was read: `git status --porcelain=v2` and
/// libgit2's status list produce the same value, and everything downstream of it is the same code.
struct WorkingTreeStatus: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// git can say how all three versions of the path differ.
        case tracked
        /// A conflict. Refuses to mark and reads unviewed (ADR-007).
        case unmerged
        /// git is not tracking the path, or is ignoring it. A wholly untracked *directory* is one
        /// entry, so an untracked file can be missing from the status altogether — which reads
        /// unviewed, as it should.
        case untracked
    }

    let path: String
    /// The rename or copy source.
    let originalPath: String?
    let kind: Kind
    /// git's `X`: `HEAD` against the index. `.` means nothing is staged.
    let index: Character
    /// git's `Y`: the index against the worktree. `.` means the two agree entirely.
    let worktree: Character

    /// Nothing of this path is staged, so no hunk of it can be viewed.
    var isUnstaged: Bool { kind != .tracked || index == "." }
    /// The index entry equals the worktree entry — content and mode (ADR-009).
    var isFullyStaged: Bool { kind == .tracked && worktree == "." }
    /// The index sits between `HEAD` and the worktree, which is the only case that needs a
    /// second diff to answer per hunk.
    var isPartlyStaged: Bool { !isUnstaged && !isFullyStaged }

    /// What the *index* records about the path, which is what a residue row shows.
    var stagedChange: FileChange {
        switch index {
        case "A": .added
        case "D": .deleted
        case "R": originalPath.map { .renamed(from: $0) } ?? .modified
        case "C": originalPath.map { .copied(from: $0) } ?? .modified
        default: .modified
        }
    }
}

/// What of a working tree the index already holds (ADR-009), derived from a status read and a
/// per-file alignment — and from nothing else.
///
/// Deliberately free of git: both working-tree implementations resolve the same three inputs their
/// own way and hand them here, so the mark rules — the residue veto, the mid-run partial, the
/// hunkless file — exist once and cannot drift between them.
enum WorkingTreeMarks {
    /// The files whose index sits *between* `HEAD` and the worktree, and which therefore need the
    /// second diff — for a hunk's own mark bookkeeping where it has one, and for the index-only
    /// residue a display diff cannot show at all where it does not (ADR-009). Everywhere else
    /// every hunk of a file has the same answer.
    static func needingAlignment(among files: [ChangedFile], by status: [String: WorkingTreeStatus]) -> [ChangedFile] {
        files.filter { status[$0.path]?.isPartlyStaged == true }
    }

    /// Stamps every file — and every hunk — with whether the index already holds it.
    ///
    /// File level is the *whole* index entry against the whole worktree entry, so one answer covers
    /// content, the mode bit and a binary blob alike (ADR-009).
    ///
    /// - Parameters:
    ///   - files: The files the review lists.
    ///   - status: One entry per path git has something to say about.
    ///   - alignments: What of a path has *not* reached the index yet, at no context at all, for
    ///     each file ``needingAlignment(among:by:)`` named. A path absent from this dictionary is a
    ///     path whose answer was unalignable, and no hunk of it can be shown as viewed — which is
    ///     the safe direction.
    static func marked(
        _ files: [ChangedFile],
        by status: [String: WorkingTreeStatus],
        alignedBy alignments: [String: [DiffHunk]]
    ) -> [ChangedFile] {
        files.map { file in
            let isViewed = status[file.path]?.isFullyStaged == true
            guard case let .text(hunks) = file.diff, !hunks.isEmpty else {
                return ChangedFile(path: file.path, change: file.change, diff: file.diff, isViewed: isViewed)
            }
            let unstaged = alignments[file.path]
            let marked = hunks.map { hunk in
                var hunk = hunk
                // Only which lines the index holds is stamped; the run and hunk verdicts derive
                // from it, so a *mid-run* partial reads unviewed and `Space` completes rather
                // than clears, while a seam on run boundaries renders split (ADR-009).
                if isViewed {
                    hunk.viewedLines = hunk.changeLineIDs
                    hunk.hasIndexResidue = false
                } else if let unstaged {
                    // The rows and the veto are one answer read twice (ADR-009): whatever the
                    // explanation cannot account for both gets its row and poisons this hunk's mark.
                    let marks = IndexSplice.marks(of: hunk, alignedBy: unstaged)
                    hunk.viewedLines = marks.viewedLines.sorted()
                    hunk.hasIndexResidue = marks.hasResidue
                } else {
                    hunk.viewedLines = []
                    hunk.hasIndexResidue = false
                }
                return hunk
            }
            return ChangedFile(path: file.path, change: file.change, diff: .text(marked), isViewed: isViewed)
        }
    }

    /// A file whose index differs from `HEAD` while its worktree does not — staged, then reverted
    /// on disk. A working-tree diff cannot see it, so nothing else would list it, and a `git commit`
    /// would carry content the reviewer never chose. Listed with an empty diff and unviewed:
    /// residue a commit would resurrect has to be visible in the review (ADR-009).
    static func residue(in status: [String: WorkingTreeStatus], besides listed: [ChangedFile]) -> [ChangedFile] {
        // A rename's source counts as listed: the pair already shows it, and its staged deletion
        // would otherwise arrive a second time as residue at the old path.
        let listedPaths = Set(listed.map(\.path)).union(listed.compactMap(\.change.sourcePath))
        return status.values
            .filter { $0.kind == .tracked && $0.index != "." && !listedPaths.contains($0.path) }
            .map { ChangedFile(path: $0.path, change: $0.stagedChange, diff: .text([]), isViewed: false) }
    }

    /// Adds the index-only content no display hunk reaches as pseudo-hunks of their own — a
    /// banner and removal rows, sorted among the real hunks by worktree position (ADR-009). A
    /// file the read found no fragments for, and one whose fragments explain nothing new, come
    /// back unchanged: the common case renumbers nothing.
    static func withResidueHunks(_ files: [ChangedFile], fragments: [String: [DiffHunk]]) -> [ChangedFile] {
        files.map { file in
            guard let fragments = fragments[file.path] else { return file }
            let residue = IndexSplice.residueLines(fragments: fragments, against: file.hunks)
            guard !residue.isEmpty else { return file }
            let pseudoHunks = residue.map { fragment, lines in
                DiffHunk(
                    id: 0,
                    oldStart: fragment.oldStart,
                    oldCount: fragment.oldCount,
                    newStart: fragment.anchorLine,
                    newCount: 0,
                    heading: "",
                    lines: lines.enumerated().map { index, line in
                        DiffLine(id: index, kind: line.kind, oldNumber: line.oldNumber, newNumber: line.newNumber, text: line.text)
                    },
                    isIndexResidue: true
                )
            }
            let merged = (file.hunks + pseudoHunks)
                .sorted { $0.newStart == $1.newStart ? $0.oldStart < $1.oldStart : $0.newStart < $1.newStart }
                .enumerated()
                .map { index, hunk in
                    DiffHunk(
                        id: index,
                        oldStart: hunk.oldStart,
                        oldCount: hunk.oldCount,
                        newStart: hunk.newStart,
                        newCount: hunk.newCount,
                        heading: hunk.heading,
                        lines: hunk.lines,
                        viewedLines: hunk.viewedLines,
                        hasIndexResidue: hunk.hasIndexResidue,
                        isIndexResidue: hunk.isIndexResidue
                    )
                }
            return ChangedFile(path: file.path, change: file.change, diff: .text(merged), isViewed: file.isViewed)
        }
    }

    // MARK: - What a mark writes

    /// What fills a marked region: the whole side, or a line selection's construction.
    enum RegionContent: Equatable {
        /// The region's worktree slice on stage, its `HEAD` slice on unstage — a whole mark.
        case whole
        /// Exactly these change lines staged (or unstaged) on top of what the index already
        /// holds over the hunk (ADR-009).
        case lines(DiffHunk, Set<Int>)
    }

    /// The region a mark writes: the whole hunk's, one run's slice of it, or the hunk's again
    /// with a *constructed* content for a line selection (ADR-009) — the same splice every
    /// time, differing only in the numbers and the replacement.
    struct RegionWrite: Equatable {
        let base: Range<Int>
        let worktree: Range<Int>
        let content: RegionContent
        /// A residue row's region: its worktree side is empty and has to be widened to the
        /// unstaged fragment it came from before it can be spliced.
        let isResidue: Bool
    }

    /// Only the whole row can be staged: it vanishes once marked, so there is nothing to unstage.
    private static func refuseResidue(_ hunk: DiffHunk, of file: ChangedFile) throws {
        guard hunk.isIndexResidue else { return }
        throw ReviewError.markRefused(path: file.path, reason: "a residue row can only be marked whole.")
    }

    /// Which region of the file the target names, or `nil` for a target that is about the file
    /// rather than something inside it.
    ///
    /// - Throws: `ReviewError.markRefused` when the target names a run or lines the hunk no
    ///   longer holds — the checkbox stays put and the next emission speaks (ADR-009).
    static func write(for target: MarkTarget) throws -> RegionWrite? {
        switch target {
        case let .hunk(_, hunk):
            return RegionWrite(
                base: IndexSplice.baseRegion(of: hunk),
                worktree: IndexSplice.worktreeRegion(of: hunk),
                content: .whole,
                isResidue: hunk.isIndexResidue
            )

        case let .run(file, hunk, index):
            try refuseResidue(hunk, of: file)
            let runs = hunk.changeRuns
            guard runs.indices.contains(index) else {
                // A run index that outlived its hunk must refuse, never splice a stranger's
                // region.
                throw ReviewError.markRefused(
                    path: file.path,
                    reason: "the hunk no longer holds that run."
                )
            }
            return RegionWrite(
                base: IndexSplice.baseRegion(of: runs[index]),
                worktree: IndexSplice.worktreeRegion(of: runs[index]),
                content: .whole,
                isResidue: false
            )

        case let .lines(file, hunk, ids):
            try refuseResidue(hunk, of: file)
            guard !ids.isEmpty, ids.isSubset(of: Set(hunk.changeLineIDs)) else {
                // Same refusal as a stale run: ids that no longer name change lines must
                // never pick a stranger's bytes.
                throw ReviewError.markRefused(
                    path: file.path,
                    reason: "the hunk no longer holds those lines."
                )
            }
            return RegionWrite(
                base: IndexSplice.baseRegion(of: hunk),
                worktree: IndexSplice.worktreeRegion(of: hunk),
                content: .lines(hunk, ids),
                isResidue: false
            )

        case .file:
            return nil
        }
    }

    /// The old path of a *rename*, which a mark has to record the removal of, and deliberately not
    /// of a copy: a copy's source is a second file that keeps its own life, so a mark must not
    /// touch it.
    static func renameSource(of file: ChangedFile) -> String? {
        guard case let .renamed(from) = file.change else { return nil }
        return from
    }

    /// Which files a mark can address by region at all. A binary blob and an edit-less rename
    /// have no region to name; an addition and a deletion now do too, because their one hunk's
    /// lines are lines like any other (ADR-009).
    static func addressesRegions(_ file: ChangedFile) -> Bool {
        !file.hunks.isEmpty
    }

    /// A change whose display *is* the whole file: git holds nothing of it on the other side, so
    /// there is nothing a region mark could leave partly done (ADR-007).
    static func isWholeFileChange(_ file: ChangedFile) -> Bool {
        switch file.change {
        case .added, .deleted: true
        case .modified, .renamed, .copied: false
        }
    }

    /// The lines the index should hold once the region is marked — the whole of the arithmetic a
    /// mark can get wrong, and no git in it, so the two working-tree implementations cannot drift.
    ///
    /// - Parameters:
    ///   - write: The region, and what fills it.
    ///   - viewed: Whether the region is being staged or unstaged.
    ///   - head: The `HEAD` side the region is measured against — for a mv'd pair, the *old*
    ///     path's, which is where a rename's assembled entry starts from.
    ///   - index: What the index holds for the path, or `nil` when it holds no entry for it at
    ///     all; the splice then starts from `head`.
    ///   - worktree: The file as it is on disk.
    ///   - unstaged: What of the path has not reached the index yet, at no context at all;
    ///     `nil` when the two sides cannot be lined up, which refuses.
    ///   - path: Only ever used to name a refusal.
    /// - Throws: `ReviewError.markRefused` when the alignment or the hunk no longer matches
    ///   what is on disk.
    static func splicedIndex(
        marking original: RegionWrite,
        viewed: Bool,
        head: IndexSplice.Lines,
        index: IndexSplice.Lines?,
        worktree: IndexSplice.Lines,
        alignedBy unstaged: [DiffHunk]?,
        at path: String
    ) throws -> IndexSplice.Lines {
        var write = original
        if original.isResidue {
            guard index != nil, let unstaged else {
                throw ReviewError.markRefused(
                    path: path,
                    reason: "its index and working-tree versions cannot be lined up."
                )
            }
            guard let fragment = unstaged.first(where: { IndexSplice.baseRegion(of: $0) == original.base }) else {
                throw ReviewError.markRefused(path: path, reason: "the row no longer matches what is on disk.")
            }
            write = RegionWrite(
                base: original.base,
                worktree: IndexSplice.worktreeRegion(of: fragment),
                content: original.content,
                isResidue: false
            )
        }
        // Where the region sits in the index. With no index entry of its own the index *is* the
        // old content, so the display region's own old range is already the answer; otherwise the
        // unstaged alignment has to be walked.
        let region: (index: Range<Int>, worktree: Range<Int>)
        let fragments: [DiffHunk]
        if index == nil {
            fragments = []
            region = (write.base, write.worktree)
        } else {
            guard let unstaged else {
                throw ReviewError.markRefused(
                    path: path,
                    reason: "its index and working-tree versions cannot be lined up."
                )
            }
            fragments = unstaged
            region = IndexSplice.indexRegion(of: write.worktree, alignedBy: unstaged)
        }

        let replacement: IndexSplice.Lines
        switch write.content {
        case .whole:
            replacement = viewed
                ? IndexSplice.slice(worktree, region.worktree)
                : IndexSplice.slice(head, write.base)

        case let .lines(hunk, ids):
            // What the index holds *now* decides what "these lines too" means — read at
            // write time, from the same alignment the region math walked, so two quick
            // selections compose instead of the second overwriting the first (ADR-009).
            let current = index == nil ? [] : IndexSplice.viewedLineIDs(of: hunk, alignedBy: fragments)
            let target = viewed ? current.union(ids) : current.subtracting(ids)
            guard let core = IndexSplice.constructed(
                of: hunk,
                staging: target,
                worktree: worktree,
                head: head
            ) else {
                throw ReviewError.markRefused(
                    path: path,
                    reason: "its lines on disk no longer match the diff on screen."
                )
            }
            // The alignment may have widened the replaced span onto residue straddling the
            // hunk's edge; the construction covers only the hunk, so the flanks are padded
            // with the worktree's own lines — the same flush the whole mark's slice gives
            // them, and never a silent deletion.
            let leading = IndexSplice.slice(worktree, region.worktree.lowerBound ..< write.worktree.lowerBound)
            let trailing = IndexSplice.slice(worktree, write.worktree.upperBound ..< region.worktree.upperBound)
            let parts = [leading, core, trailing]
            replacement = IndexSplice.Lines(
                lines: parts.flatMap(\.lines),
                isNewlineTerminated: parts.last { !$0.lines.isEmpty }?.isNewlineTerminated ?? true
            )
        }
        return IndexSplice.spliced(index ?? head, replacing: region.index, with: replacement)
    }

    // MARK: - The file on disk

    /// The file's bytes, read without following a trailing symlink's destination.
    ///
    /// - Throws: `ReviewError.markRefused` when the file cannot be read at all.
    static func worktreeContent(of path: String, in repository: URL) throws -> Data {
        do {
            return try Data(contentsOf: repository.appending(path: path))
        } catch {
            throw ReviewError.markRefused(path: path, reason: error.localizedDescription)
        }
    }

    /// The mode git would record for the file as it is on disk. Only the owner-execute bit
    /// matters to git, and a symlink is a mode of its own.
    ///
    /// - Throws: `ReviewError.markRefused` when the file is no longer there.
    static func worktreeMode(of path: String, in repository: URL) throws -> UInt32 {
        let target = repository.appending(path: path).path(percentEncoded: false)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: target) else {
            throw ReviewError.markRefused(path: path, reason: "the file no longer exists.")
        }
        if attributes[.type] as? FileAttributeType == .typeSymbolicLink {
            return 0o120000
        }
        let permissions = attributes[.posixPermissions] as? Int ?? 0o644
        return permissions & 0o100 == 0 ? 0o100644 : 0o100755
    }

    /// Whether a mode is ordinary file content, which is what a region splice needs on both sides.
    static func isFileContent(_ mode: UInt32?) -> Bool {
        mode == 0o100644 || mode == 0o100755
    }
}

/// One mark at a time per repository. A region mark reads the index blob, splices it and writes it
/// back, and git's lock protects each *write* rather than the cycle — so two overlapping marks
/// both read the pre-mark blob and whichever one lands second drops the other's region. The
/// checkbox would then claim what the index does not hold, which is the one invariant a mark has
/// (ADR-009). Two hunks of one file marked at review typing speed is all it takes.
///
/// An actor's own serialisation cannot do this: `await` inside an actor method lets the next call
/// in, which is exactly the window. So the marks are chained instead — each waits for the one
/// queued before it, in the order the presses arrived.
actor MarkQueue {
    static let shared = MarkQueue()

    /// One spelling per repository, so two marks on the same index cannot queue behind different
    /// keys because the reviewer opened it by a different path.
    static func key(of root: URL) -> String {
        root.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
    }

    /// The last mark queued per repository, as a task that cannot fail: a refused mark must not
    /// strand the presses behind it.
    private var tail: [String: Task<Void, Never>] = [:]

    func serialize<Answer: Sendable>(
        _ repository: String,
        _ mark: @escaping @Sendable () async throws -> Answer
    ) async throws -> Answer {
        let previous = tail[repository]
        // Detached, so the write completes as a unit even if the review that asked for it goes
        // away: a half-finished read-splice-write is worse than one that lands unobserved, and the
        // next emission is what tells the reviewer either way. Nothing below this seam reads a
        // dependency, so there are no task locals to inherit.
        let work = Task.detached {
            await previous?.value
            return try await mark()
        }
        // Registered before the first `await` here, so the queue order is the press order.
        let barrier = Task<Void, Never>.detached { _ = try? await work.value }
        tail[repository] = barrier
        defer {
            // Only the mark that is still the tail may clear it, or one queued meanwhile would
            // lose the predecessor it is waiting for.
            if tail[repository] == barrier {
                tail[repository] = nil
            }
        }
        return try await work.value
    }
}
