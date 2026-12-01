import Foundation
import Git2
import Models

/// The mark, written straight into the index rather than through four `git` invocations.
///
/// Everything a mark *means* is `WorkingTreeMarks`', shared with the shell-out: which region the
/// target names, and what the index should hold once it is marked. What is here is the index —
/// `git_index_get_bypath` for what it holds, `git_blob_create_from_buffer` for the spliced content,
/// `git_index_add` for the entry, one `git_index_write` at the end.
///
/// The one place the two implementations part company is what they refuse. libgit2 runs **no
/// external filter**, so a path git would clean through one cannot be staged here at all: the
/// file's bytes would land where a pointer belongs and the next commit would carry the payload
/// instead of the pointer — corruption rather than degradation. A changed symlink and a submodule
/// are the same shape one level down, so all three refuse (issue #48). Reading is untouched: a
/// typechange still renders, it simply cannot be checked off hunk by hunk.
extension LibGit2 {
    /// `@concurrent` because discovering the repository blocks on the file system; the mark itself
    /// runs in `MarkQueue`'s own task, one at a time per repository.
    @concurrent
    static func setViewed(
        _ target: MarkTarget,
        _ viewed: Bool,
        inRepositoryContaining directory: URL
    ) async throws {
        do {
            let root = try root(of: directory)
            try await MarkQueue.shared.serialize(MarkQueue.key(of: root)) {
                try mark(target, viewed: viewed, in: root)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ReviewError {
            guard case .markRefused = error else {
                throw ReviewError.markRefused(path: target.path, reason: error.localizedDescription)
            }
            throw error
        } catch {
            // libgit2's own message where there is one: "index.lock exists" says far more about a
            // refused mark than a re-worded version of it would.
            throw ReviewError.markRefused(path: target.path, reason: error.localizedDescription)
        }
    }

    /// Synchronous on purpose: a `git_repository` and its index belong to one thread at a time, so
    /// the whole read-splice-write is one pass with no suspension in it.
    private static func mark(_ target: MarkTarget, viewed: Bool, in root: URL) throws {
        let repository = try open(root)
        let base = try repository.headTree()
        let index = try repository.index()
        let file = target.file
        let source = WorkingTreeMarks.renameSource(of: file)
        let paths = [file.path] + [source].compactMap(\.self)

        try refuseUnmerged(paths, in: index)
        try refuseFiltered(paths, in: repository)
        try refuseStagedOnlyLoss(target, viewed: viewed)
        try refuseLiveStagedOnlyLoss(
            target,
            viewed: viewed,
            paths: paths,
            source: source,
            base: base,
            in: root,
            repository: repository,
            index: index
        )
        guard let write = try WorkingTreeMarks.write(for: target), WorkingTreeMarks.addressesRegions(file) else {
            try markWholeFile(file, viewed: viewed, source: source, base: base, in: root, index: index)
            return
        }
        if !viewed, write.isResidue {
            throw ReviewError.markRefused(
                path: file.path,
                reason: "it is staged content the working tree no longer has; there is nothing of it to unstage."
            )
        }
        guard try addressesFileContent(file, source: source, base: base, in: root, index: index) else {
            // An addition or a deletion has no region to fail to splice into — its display is
            // the whole file already, so it falls back rather than refusing (ADR-007).
            guard WorkingTreeMarks.isWholeFileChange(file) else {
                throw ReviewError.markRefused(
                    path: file.path,
                    // Names the way out: the file-level mark records these correctly, and never
                    // splices, so it is the gesture that still works here.
                    reason: "git does not store both of its sides as file content, so only the whole file can be marked."
                )
            }
            try markWholeFile(file, viewed: viewed, source: source, base: base, in: root, index: index)
            return
        }
        try markRegion(
            write,
            in: file,
            viewed: viewed,
            source: source,
            base: base,
            root: root,
            repository: repository,
            index: index
        )
    }

    /// A conflict refuses to mark and reads unviewed: staging a conflicted file would *resolve*
    /// it — a semantic act well past ADR-009's carve-out — and unstaging one would destroy
    /// the merge stages.
    private static func refuseUnmerged(_ paths: [String], in index: Git2Index) throws {
        guard !paths.contains(where: { index.hasConflict(at: $0) }) else {
            throw ReviewError.markRefused(
                path: paths[0],
                reason: "it has unresolved merge conflicts."
            )
        }
    }

    /// A path whose gitattributes hand its content to a filter — `filter=lfs` and every driver
    /// like it. libgit2 has no driver to run, so staging it would write the working file's bytes
    /// where the pointer belongs, and the next commit would put the payload in git (issue #48).
    /// The refusal is both ways round on purpose: a checkbox that only moves one way would claim
    /// the path is markable when it is not.
    private static func refuseFiltered(_ paths: [String], in repository: Git2Repository) throws {
        for path in paths {
            guard let filter = try repository.filterName(for: path) else { continue }
            throw ReviewError.markRefused(
                path: path,
                reason: "its content goes through the ‘\(filter)’ filter, which this app cannot run."
            )
        }
    }

    /// Staged-only content — index differing from both `HEAD` and the working tree — is in no
    /// other place than the index, so a mark or unmark that rewrites the region (or the whole
    /// file) it sits in would destroy it without a trace. Refused instead, naming the way out:
    /// the residue row's own mark is the one explicit act that discards it, and `git` is the other.
    ///
    /// A residue row marked *itself* is that explicit act and passes; every other target is
    /// refused when the hunk it rewrites — or, for a whole file, any hunk — carries residue.
    private static func refuseStagedOnlyLoss(_ target: MarkTarget, viewed: Bool) throws {
        let hasLoss: Bool
        switch target {
        case let .hunk(_, hunk), let .run(_, hunk, _), let .lines(_, hunk, _):
            hasLoss = hunk.hasIndexResidue && !hunk.isIndexResidue

        case let .file(file):
            // A file that is nothing but residue is the residue row itself, whole: marking it is
            // the explicit discard, so it passes. Unmarking it would reset to `HEAD` and still drop it.
            hasLoss = hasStagedOnlyContent(file) && !(viewed && file.isWhollyIndexResidue)
        }
        guard hasLoss else { return }
        throw stagedOnlyRefusal(path: target.path)
    }

    /// The same guard, read from the index `mark` just opened rather than from the residue flags the
    /// UI sent — which are blind to a binary file (no lines, so no residue rows), to a staged edit
    /// under a rename (the old path shows no hunks at all) and to anything staged after the review
    /// was read.
    ///
    /// An entry is staged-only when its blob is neither `HEAD`'s nor the worktree's, cleaned the way
    /// `git add` would. Text at the file's own path is left to the flag check: a partly staged hunk
    /// differs from both ends by design and marks fine. A binary file has no such middle, and the
    /// old half of a rename is dropped from the index outright, so both are checked here.
    private static func refuseLiveStagedOnlyLoss(
        _ target: MarkTarget,
        viewed: Bool,
        paths: [String],
        source: String?,
        base: Git2Tree?,
        in root: URL,
        repository: Git2Repository,
        index: Git2Index
    ) throws {
        // The explicit discards: marking a residue row itself, or a file that is nothing but residue.
        switch target {
        case let .hunk(_, hunk), let .run(_, hunk, _), let .lines(_, hunk, _):
            if hunk.isIndexResidue { return }

        case let .file(file):
            if viewed, file.isWhollyIndexResidue { return }
        }
        for path in paths {
            guard let entry = index.entry(at: path), WorkingTreeMarks.isFileContent(entry.mode) else { continue }
            let committed = try base?.entry(at: path)?.id
            guard entry.id != committed else { continue }
            let staged = try repository.blob(withID: entry.id)
            let onDisk = isOnDisk(path, below: root) ? try? WorkingTreeMarks.worktreeContent(of: path, in: root) : nil
            let isOwnText = path != source && !isBinary(staged) && !(onDisk.map(isBinary) ?? false)
            if isOwnText { continue }
            if let onDisk, try repository.hashBlob(repository.cleaned(onDisk, at: path)) == entry.id { continue }
            throw stagedOnlyRefusal(path: target.path)
        }
    }

    /// git's own test: a NUL byte in the first 8000.
    private static func isBinary(_ data: Data) -> Bool {
        data.prefix(8000).contains(0)
    }

    private static func hasStagedOnlyContent(_ file: ChangedFile) -> Bool {
        file.hunks.contains { $0.isIndexResidue || $0.hasIndexResidue }
    }

    private static func stagedOnlyRefusal(path: String) -> ReviewError {
        ReviewError.markRefused(
            path: path,
            reason: "\(path) has content staged only in the index, and this would overwrite it. "
                + "Press Space on its 'Staged, not on disk' row to discard it, or unstage or commit it with git first."
        )
    }

    /// Whether the region splice can address both sides of the change: ordinary file content on
    /// disk, and on the recorded side too — a fresh addition simply has none yet (ADR-009).
    private static func addressesFileContent(
        _ file: ChangedFile,
        source: String?,
        base: Git2Tree?,
        in root: URL,
        index: Git2Index
    ) throws -> Bool {
        // No-follow, so the entry under review is the symlink itself and never what it resolves
        // to. A gitlink fails here too: a submodule is a directory on disk.
        let target = root.appending(path: file.path).path(percentEncoded: false)
        if let attributes = try? FileManager.default.attributesOfItem(atPath: target) {
            guard attributes[.type] as? FileAttributeType == .typeRegular else { return false }
        } else {
            // Nothing on disk is precisely what a deletion is; any other shape missing here
            // is wrong (ADR-009).
            guard case .deleted = file.change else { return false }
        }
        // And the side the region is spliced *into*: the index's entry where there is one, else
        // the `HEAD` blob a mv'd pair starts from.
        var recorded = index.entry(at: file.path)?.mode
        if recorded == nil, let base {
            recorded = try base.entry(at: source ?? file.path)?.mode
        }
        // An addition has no such side at all — that is not a refusal (ADR-009).
        if recorded == nil, case .added = file.change {
            return true
        }
        return WorkingTreeMarks.isFileContent(recorded)
    }

    // MARK: - A whole file

    /// What `git add -A` and `git reset` mean for one path, spelled out: a file still on disk is
    /// recorded as it is — content, mode bit, a symlink as the path it names, a submodule as the
    /// commit it stands at — and one that is gone is recorded as a removal, which is what the old
    /// half of a move is. An addition returns to untracked when it is unmarked, and stays listed,
    /// because it is still an addition in the changed-file set.
    private static func markWholeFile(
        _ file: ChangedFile,
        viewed: Bool,
        source: String?,
        base: Git2Tree?,
        in root: URL,
        index: Git2Index
    ) throws {
        // The region path falls back here for additions and deletions, so the guard repeats.
        guard !hasStagedOnlyContent(file) || (viewed && file.isWhollyIndexResidue) else {
            throw stagedOnlyRefusal(path: file.path)
        }
        let paths = [file.path] + [source].compactMap(\.self)
        guard viewed else {
            try reset(paths, to: base, in: index)
            return
        }
        for path in paths {
            if isOnDisk(path, below: root) {
                try index.addFromWorkingTree(path)
            } else {
                try index.remove(path)
            }
        }
        try index.write()
    }

    /// `git reset <base> -- <paths>`: each path back to what the base tree records for it, or out
    /// of the index altogether where the base has nothing.
    private static func reset(_ paths: [String], to base: Git2Tree?, in index: Git2Index) throws {
        for path in paths {
            if let entry = try base?.entry(at: path) {
                try index.add(entry)
            } else {
                try index.remove(path)
            }
        }
        try index.write()
    }

    /// Whether the path is still there, without following a trailing symlink — a dangling link is
    /// a file git records, not a file that is gone.
    private static func isOnDisk(_ path: String, below root: URL) -> Bool {
        let target = root.appending(path: path).path(percentEncoded: false)
        return (try? FileManager.default.attributesOfItem(atPath: target)) != nil
    }

    // MARK: - One hunk's region

    /// Stage or unstage one region by splicing a new blob and pointing the index entry at it — see
    /// `IndexSplice` for why a patch cannot do this. The region arrives resolved, so this function
    /// cannot know — or care — whether it spans a hunk, one of its runs or a selection of its
    /// lines (ADR-009).
    private static func markRegion(
        _ write: WorkingTreeMarks.RegionWrite,
        in file: ChangedFile,
        viewed: Bool,
        source: String?,
        base: Git2Tree?,
        root: URL,
        repository: Git2Repository,
        index: Git2Index
    ) throws {
        // A mv'd pair has no index entry for the new path yet, so a mark's starting point is the
        // old path's `HEAD` blob: the entry a rename assembles holds the old content with the
        // marked region already spliced into it.
        let basePath = source ?? file.path
        let head: IndexSplice.Lines
        if let committed = try base?.blob(at: basePath) {
            head = IndexSplice.lines(of: committed)
        } else if case .added = file.change {
            // A brand-new file — including one in a repository with no commits at all — is
            // measured against nothing.
            head = .empty
        } else {
            throw ReviewError.markRefused(
                path: file.path,
                reason: "it has no committed version for the mark to be measured against."
            )
        }

        // An addition has nothing staged yet; a fully staged deletion has nothing *because* it
        // already landed — its index side is `.empty`, not absent (ADR-009).
        let isGone = !isOnDisk(file.path, below: root)
        let entry = index.entry(at: file.path)
        let current: IndexSplice.Lines?
        if let entry {
            current = IndexSplice.lines(of: try repository.blob(withID: entry.id))
        } else if isGone {
            current = .empty
        } else {
            current = nil
        }
        let worktree: IndexSplice.Lines
        if isGone {
            worktree = .empty
        } else {
            worktree = IndexSplice.lines(of: try WorkingTreeMarks.worktreeContent(of: file.path, in: root))
        }

        let spliced = try WorkingTreeMarks.splicedIndex(
            marking: write,
            viewed: viewed,
            head: head,
            index: current,
            worktree: worktree,
            alignedBy: current == nil ? nil : try unstagedHunks(of: file.path, in: repository),
            at: file.path
        )
        let content = IndexSplice.content(of: spliced)

        // The unmark that leaves the index equal to the base is the file's *last*, and a reset is
        // precisely that: the base's content at the base's mode, so the mode bit a mark staged
        // never stays behind, and a rename's old path comes back in the same breath.
        if !viewed, content == IndexSplice.content(of: head) {
            try reset([file.path] + [source].compactMap(\.self), to: base, in: index)
            return
        }
        // A deletion staged down to nothing records a removal — an empty blob would show the
        // file as emptied rather than gone (ADR-009).
        if isGone, content.isEmpty {
            try index.remove(file.path)
            try index.write()
            return
        }

        // Staging any region carries the worktree's mode; a mark that only unstages part of the
        // file leaves the index's own mode where it was.
        let mode: UInt32
        if isGone {
            // A deletion has no worktree mode to read at all, so it falls back to what is
            // already recorded of it.
            if let entryMode = entry?.mode {
                mode = entryMode
            } else if let baseMode = try base?.entry(at: basePath)?.mode {
                mode = baseMode
            } else {
                throw ReviewError.markRefused(path: file.path, reason: "it has no recorded mode to fall back to.")
            }
        } else if viewed {
            mode = try WorkingTreeMarks.worktreeMode(of: file.path, in: root)
        } else {
            mode = try entry?.mode ?? WorkingTreeMarks.worktreeMode(of: file.path, in: root)
        }
        // The spliced bytes still have to be cleaned the way `hash-object --path` cleans them:
        // the worktree slices in them have not been through the line-ending filter, where the
        // blob slices have. A path behind any filter libgit2 cannot run never reaches here.
        let id = try repository.writeBlob(repository.cleaned(content, at: file.path))
        try index.add(Git2Entry(path: file.path, mode: mode, id: id))
        if let source {
            // The first staged region also records the old path's removal: marking every hunk
            // has to assemble a *move*, never an addition that leaves the old path tracked.
            try index.remove(source)
        }
        try index.write()
    }

    /// What of `path` has *not* reached the index yet. No context at all, so each hunk covers
    /// exactly the lines that differ — the boundaries are what the region arithmetic reads.
    ///
    /// `nil` when the answer is unalignable — a binary blob has no lines to align — which refuses
    /// the mark rather than splicing against a guess.
    private static func unstagedHunks(of path: String, in repository: Git2Repository) throws -> [DiffHunk]? {
        let diff = try repository.diffIndexToWorkingTree(Git2DiffOptions(contextLines: 0, paths: [path]))
        var patch = ""
        for (index, delta) in diff.deltas.enumerated() where delta.newPath == path {
            patch += try diff.patch(at: index)
        }
        guard case let .text(hunks) = UnifiedDiff.combine(UnifiedDiff.parse(patch)) else { return nil }
        return hunks
    }
}
