import Dependencies
import Foundation
import Git2
import Models
import Sharing

extension ReviewAdapter {
    /// The working-tree review: the tree against `HEAD`, and the index to say what of it is already
    /// viewed — one review, no mode parameter (ADR-005). The index is also the only thing it
    /// writes, and only where a mark asks it to (ADR-009).
    ///
    /// Read *and* written through libgit2, which is what lets the app run sandboxed: it is the only
    /// implementation of the working-tree half, and the `git` shell-out it replaced is gone
    /// (ADR-007).
    ///
    /// One thing the shell-out did that this deliberately does not: a path libgit2 cannot
    /// round-trip — one behind a filter it has no driver for, a changed symlink, a submodule —
    /// refuses the mark instead of staging something else (ADR-007). Reading is untouched.
    public static let libGit2 = Self(
        // The range is taken and ignored: a working tree has no "last review" to measure from — it
        // is diffed against `HEAD` every time, which is the whole of what it can answer.
        changedFiles: { review, context, _ in
            let repository = try resolvedURL(for: review, operation: "changedFiles")
            return ChangeSet(files: try await LibGit2.changedFiles(in: repository, context: context))
        },
        changes: { review, context, _ in
            // A `.pullRequest` ref reaching here — or a `GrantID` the store no longer holds — is a
            // backstop routing makes unreachable (ADR-005): reported through the stream, since this
            // endpoint has no `throws` to carry it.
            guard case let .workingTree(grant) = review, let repository = Self.url(for: grant) else {
                return AsyncStream { continuation in
                    continuation.yield(.failure(ReviewError.unsupported(operation: "changes", review: review)))
                    continuation.finish()
                }
            }
            // A working tree carries no notice: it is read whole every time, so there is nothing
            // about the list itself to admit (see `ChangeSet`).
            return WorkingTreeWatcher.watchedChanges(in: repository) {
                ChangeSet(files: try await LibGit2.changedFiles(in: repository, context: context))
            }
        },
        setViewed: { review, target, viewed in
            let repository = try resolvedURL(for: review, operation: "setViewed")
            try await LibGit2.setViewed(target, viewed, inRepositoryContaining: repository)
        },
        show: { review, file, line in
            // Not a git operation either — find the root, resolve the project to hand Xcode, send
            // the Apple event. `xcodeProject(for:)` is what lets a missing Xcode degrade silently
            // instead of throwing: neither it nor `externalEditor.open` throws.
            guard case let .workingTree(grant) = review else {
                throw ReviewError.unsupported(operation: "show", review: review)
            }
            let repository = try resolvedURL(for: review, operation: "show")
            @Dependency(\.externalEditor) var externalEditor
            externalEditor.open(repository.appending(path: file), line, xcodeProject(for: repository, grant: grant))
        },
        read: { review, path in
            let repository = try resolvedURL(for: review, operation: "read")
            return try await WorkingTreeEdit.read(path, in: LibGit2.root(of: repository))
        },
        write: { review, contribution in
            guard case let .text(text) = contribution else {
                // Unreachable by design: a working tree keeps review notes in the file itself, so
                // nothing routes a remark here — a `t` session commits an ordinary edit instead.
                throw ReviewError.unsupported(operation: "write", review: review)
            }
            // Not a git operation at all — read the bytes, splice, replace — so the port has
            // nothing to do here beyond finding the root the edit's path is relative to.
            let repository = try resolvedURL(for: review, operation: "write")
            let edit = FileEdit(text)
            try await WorkingTreeEdit.apply(edit, in: LibGit2.root(of: repository))
            return .written(inverse: edit.inverse)
        },
        conclude: { review, verdict, message in
            // `availableVerdicts` offers only `.approve` for a working tree — there is nobody to
            // reject or comment to — so anything else reaching here is a caller's own bug.
            guard verdict == .approve else {
                throw ReviewError.unsupported(operation: "conclude", review: review)
            }
            let repository = try resolvedURL(for: review, operation: "conclude")
            let opened = try LibGit2.open(repository)

            guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ReviewError.concludeRefused(reason: "the message is empty.")
            }
            if let conflicted = try opened.status().first(where: \.isConflicted) {
                throw ReviewError.concludeRefused(reason: "‘\(conflicted.path)’ is still conflicted.")
            }

            let index = try opened.index()
            let tree = try index.writeTree()
            if let head = try opened.headTree() {
                guard tree != head.id else {
                    throw ReviewError.concludeRefused(reason: "nothing is marked viewed.")
                }
            } else {
                guard !index.isEmpty else {
                    throw ReviewError.concludeRefused(reason: "nothing is marked viewed.")
                }
            }

            guard let author = try Self.commitIdentity(for: opened) else {
                throw ReviewError.concludeRefused(
                    reason: "no identity is granted or set — add one in Settings ▸ Commit Identity."
                )
            }
            _ = try opened.commit(tree: tree, message: message, author: author)
        }
    )

    /// The commit identity chain: this repository's own local config first — git's own rule, the
    /// local layer wins — then the gitconfig file granted in Settings, read in isolation
    /// (ADR-007), then the Settings fields typed by hand. `nil` only when none of the three names
    /// both `user.name` and `user.email`.
    private static func commitIdentity(for repository: Git2Repository) throws -> Git2Signature? {
        if let local = try repository.localIdentity() {
            return local
        }
        if let granted = try Self.grantedGitConfigIdentity() {
            return granted
        }
        @Shared(.appStorage("authorName")) var authorName = ""
        @Shared(.appStorage("authorEmail")) var authorEmail = ""
        guard !authorName.isEmpty, !authorEmail.isEmpty else { return nil }
        return Git2Signature(name: authorName, email: authorEmail)
    }

    /// The granted gitconfig file, read through the same resolve-then-scope every other grant goes
    /// through (`WorkingTreeGrants.holdGrant`) — a stored *path* is only ever the label a resolved
    /// bookmark happens to carry, and reading it directly works only in the granting session: past
    /// a relaunch there is no scope behind it and the read fails `EACCES`, which `try?` alone would
    /// swallow as "not granted" rather than the resolvable grant it still is.
    private static func grantedGitConfigIdentity() throws -> Git2Signature? {
        @Shared(.appStorage("gitConfigGrant")) var gitConfigGrant: GrantID?
        guard let gitConfigGrant, let entry = GrantStore.entry(for: gitConfigGrant),
              let file = SecurityScope.resolve(entry.bookmark) else { return nil }
        SecurityScope.take(file)
        defer { SecurityScope.give(file) }
        return try? Git2Config.identity(fromFileAt: file)
    }

    /// A `.pullRequest` ref reaching this adapter is a backstop routing makes unreachable, and so
    /// is a `GrantID` the store no longer holds (ADR-005).
    private static func resolvedURL(for review: ReviewRef, operation: String) throws -> URL {
        guard case let .workingTree(grant) = review, let url = Self.url(for: grant) else {
            throw ReviewError.unsupported(operation: operation, review: review)
        }
        return url
    }

    /// What a `GrantID` addresses — read from the store directly rather than through
    /// `WorkingTreeGrants`' own client, which answers a label and a scope but never a raw path.
    private static func url(for grant: GrantID) -> URL? {
        GrantStore.entry(for: grant).map { URL(filePath: $0.path) }
    }

    /// The named project, else what the DerivedData scan finds, else the repository itself — `o`'s
    /// resolution chain, read here rather than passed in, so `show` needs nothing above
    /// the seam beyond the review, the file and the line.
    ///
    /// The DerivedData grant's id is read by its own key — `SettingsFeature`'s, spelled out rather
    /// than named through its accessor, since an adapter may not import the UI target that owns
    /// it. `@Shared` dedupes by this underlying storage identity, not by which symbol names it, so
    /// both sides still read and write the same default.
    private static func xcodeProject(for repository: URL, grant: GrantID) -> URL {
        if let chosen = GrantStore.entry(for: grant)?.xcodeProject {
            return URL(filePath: chosen)
        }
        @Shared(.appStorage("derivedDataGrant")) var derivedDataGrant: GrantID?
        @Dependency(\.xcodeProjectFinder) var xcodeProjectFinder
        guard let derivedDataGrant, let found = xcodeProjectFinder.find(repository, derivedDataGrant) else {
            return repository
        }
        return found
    }
}

/// The working-tree read, over libgit2 rather than over `/usr/bin/git`.
///
/// Why at all: the `git` on a Mac is the Command Line Tools shim, absent on a clean machine, and a
/// sandboxed child process inherits the sandbox *and* the container as `$HOME` — so `~/.gitconfig`
/// silently becomes a different, empty file and `core.excludesFile` stops existing without a word
/// (issue #48). A library call has neither problem, which is what let the shell-out go entirely
/// (ADR-007).
///
/// Every entry point is one synchronous pass hopped off the caller's actor exactly once: these are
/// library calls on a single repository handle, and a `git_repository` belongs to one thread at a
/// time.
enum LibGit2 {
    @concurrent
    static func changedFiles(in repository: URL, context: DiffContext) async throws -> [ChangedFile] {
        try read(in: repository, context: context)
    }

    /// A remote's fetch URL, for the pull request `--pr` resolves without a number
    /// (*Launch arguments*). `nil` when the repository has no remote by that name.
    @concurrent
    static func remoteURL(named name: String, in directory: URL) async throws -> String? {
        try open(directory).remoteURL(named: name)
    }

    /// The branch `HEAD` is on, or `nil` on a detached head and before the first commit — neither
    /// of which names a branch a pull request could be found by.
    @concurrent
    static func currentBranch(in directory: URL) async throws -> String? {
        try open(directory).currentBranch()
    }

    /// The root the reported paths are relative to — `rev-parse --show-toplevel`'s answer, found by
    /// walking up from the folder the reviewer opened.
    static func root(of directory: URL) throws -> URL {
        let repository = try open(directory)
        guard let workdir = repository.workdir else {
            throw ReviewError.notARepository(path: directory.path(percentEncoded: false))
        }
        return workdir
    }

    private static func read(in directory: URL, context: DiffContext) throws -> [ChangedFile] {
        let repository = try open(directory)
        guard let root = repository.workdir else {
            throw ReviewError.notARepository(path: directory.path(percentEncoded: false))
        }
        // `nil` is the no-commits-yet case, and every diff below reads it as the empty tree — so a
        // freshly scaffolded project's staged files still come through as additions.
        let base = try repository.headTree()
        let status = try status(of: repository)
        let tracked = try trackedChanges(in: repository, against: base, context: context)
        let trackedPaths = Set(tracked.map(\.path))
        // A file removed from the index but left on disk (`git rm --cached`) is reported by both
        // halves. Keeping both would put the same path in the tree twice, and the path is the
        // identity everything else keys on.
        let untracked = try untrackedAdditions(in: repository)
            .filter { !trackedPaths.contains($0.path) }
        let listed = pairUnstagedMoves(
            tracked: tracked,
            untracked: untracked,
            in: repository,
            below: root,
            against: base,
            context: context
        )
        let residue = WorkingTreeMarks.residue(in: status, besides: listed)
        // A residue-only file never reached `needingAlignment` — nothing lists it with hunks to
        // align against — so its own path is added here, the one place both populations meet.
        let alignedPaths = WorkingTreeMarks.needingAlignment(among: listed, by: status).map(\.path)
            + residue.map(\.path)
        let aligned = try alignments(for: alignedPaths, in: repository)

        let marked = WorkingTreeMarks.marked(listed, by: status, alignedBy: aligned)
        return (WorkingTreeMarks.withResidueHunks(marked, fragments: aligned)
            + WorkingTreeMarks.withResidueHunks(residue, fragments: aligned))
            .sorted { $0.path < $1.path }
    }

    // MARK: - Locating the review

    /// `git_repository_discover` does what `rev-parse --show-toplevel` did: it finds the repository
    /// that *contains* the folder the reviewer chose. Without it the halves below would disagree
    /// about what paths are relative to.
    static func open(_ directory: URL) throws -> Git2Repository {
        guard FileManager.default.folderExists(at: directory) else {
            throw ReviewError.notARepository(path: directory.path(percentEncoded: false))
        }
        let repository: Git2Repository
        do {
            repository = try Git2Repository.discover(from: directory)
        } catch {
            throw ReviewError.notARepository(path: directory.path(percentEncoded: false))
        }
        guard !repository.isBare else {
            throw ReviewError.notARepository(path: directory.path(percentEncoded: false))
        }
        if let rules = grantedGlobalIgnoreRules() {
            try repository.addIgnoreRules(rules)
        }
        return repository
    }

    /// The global ignore file granted in Settings, read through the same resolve-then-scope as the
    /// gitconfig grant — `nil` when none is granted or it no longer reads, as with no file at all.
    private static func grantedGlobalIgnoreRules() -> String? {
        @Shared(.appStorage("globalIgnoreGrant")) var globalIgnoreGrant: GrantID?
        guard let globalIgnoreGrant, let entry = GrantStore.entry(for: globalIgnoreGrant),
              let file = SecurityScope.resolve(entry.bookmark) else { return nil }
        SecurityScope.take(file)
        defer { SecurityScope.give(file) }
        return try? String(contentsOf: file, encoding: .utf8)
    }

    // MARK: - The two halves of a working-tree diff

    /// Everything git already knows about: staged and unstaged changes together, which is exactly a
    /// diff of the working tree against `base`.
    ///
    /// One diff, not one per file. The shell-out had to run a diff per file because a bulk patch has
    /// to be paired back up with the file list positionally and that pairing is not sound; a
    /// `git_diff` carries the path on every delta, so there is nothing to pair.
    private static func trackedChanges(
        in repository: Git2Repository,
        against base: Git2Tree?,
        context: DiffContext
    ) throws -> [ChangedFile] {
        let diff = try repository.diff(
            from: base,
            toWorkingTree: Git2DiffOptions(contextLines: context.lines)
        )
        try diff.detectRenames()
        let files = try changedFiles(in: diff)

        // An unmerged path has three index entries and no single one, so the diff that reads the
        // index has nothing to show for it — while the conflict markers sitting in the file are
        // the one thing a reviewer needs to see there. They come from a second diff that
        // leaves the index out, asked for only when there is a conflict to ask about.
        let conflicted = Set(diff.deltas.filter { $0.change == .conflicted }.map(\.newPath))
        guard !conflicted.isEmpty else { return files }
        let direct = try repository.diff(
            from: base,
            toWorkingTreeIgnoringIndex: Git2DiffOptions(
                contextLines: context.lines,
                paths: conflicted.sorted()
            )
        )
        let resolved = Dictionary(
            try changedFiles(in: direct).map { ($0.path, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return files.map { conflicted.contains($0.path) ? resolved[$0.path] ?? $0 : $0 }
    }

    /// Files git is not tracking yet, each one an addition against nothing.
    ///
    /// The shell-out's `--no-index` call against `/dev/null` disappears rather than being ported:
    /// asking the index-to-worktree diff to include untracked content answers the same question
    /// from inside the repository, which is also the only form a sandbox can serve.
    ///
    /// Deliberately not given the review's context size, exactly as before: every line of a new file
    /// is an addition, so there is no unchanged line for a wider context to reveal.
    private static func untrackedAdditions(in repository: Git2Repository) throws -> [ChangedFile] {
        let diff = try repository.diffIndexToWorkingTree(Git2DiffOptions(includesUntracked: true))
        return try diff.deltas.enumerated().compactMap { index, delta in
            guard delta.change == .untracked else { return nil }
            return ChangedFile(
                path: delta.newPath,
                change: .added,
                diff: UnifiedDiff.combine(UnifiedDiff.parse(try diff.patch(at: index)))
            )
        }
    }

    /// Collapses a diff's deltas into one `ChangedFile` per path.
    ///
    /// A type change — a file replaced by a symlink — arrives as a deletion and an addition of the
    /// *same* path, which is also how `git diff` prints it: two patch sections for one
    /// `--name-status` record. The path is the identity the file tree and both `ForEach` loops key
    /// on, so the two sections are combined into the one file they describe, and the change reads
    /// as `modified` — git's `T`.
    private static func changedFiles(in diff: Git2Diff) throws -> [ChangedFile] {
        var order: [String] = []
        var sections: [String: [(delta: Git2Delta, patch: String)]] = [:]
        for (index, delta) in diff.deltas.enumerated() where delta.change != .unmodified {
            if sections[delta.newPath] == nil {
                order.append(delta.newPath)
            }
            sections[delta.newPath, default: []].append((delta, try diff.patch(at: index)))
        }

        return order.compactMap { path in
            guard let group = sections[path], let first = group.first else { return nil }
            return ChangedFile(
                path: path,
                change: group.count > 1 ? .modified : change(of: first.delta),
                diff: UnifiedDiff.combine(UnifiedDiff.parse(group.map(\.patch).joined()))
            )
        }
    }

    /// A type change, a conflict and anything newer all read as "the content moved" — which is
    /// what the shell-out's name-status parse did with `T` and `U` too.
    private static func change(of delta: Git2Delta) -> FileChange {
        switch delta.change {
        case .added, .untracked: .added
        case .deleted: .deleted
        case .renamed: .renamed(from: delta.oldPath)
        case .copied: .copied(from: delta.oldPath)
        case .modified, .typeChange, .conflicted, .ignored, .unreadable, .unmodified: .modified
        }
    }

    // MARK: - Unstaged moves

    /// Merges the two halves, pairing tracked deletions with untracked files into renames exactly
    /// as GitHub would.
    ///
    /// git cannot make this pairing in place: rename detection runs inside a diff, and an untracked
    /// file never appears in one — so a file moved with `mv` rather than `git mv` reads as a
    /// deletion plus an unrelated addition. The shell-out materialised both sides into a throwaway
    /// directory pair; `Git2RenameFinder` builds them as trees in an in-memory object database
    /// instead, so nothing is written anywhere — not to a temporary directory, and above all not
    /// into the repository under review, which must not gain a loose object because a move was
    /// rendered.
    ///
    /// A pure move pairs with no hunks (like a staged R100), a move with edits keeps only those
    /// edits as its diff, and a file rewritten past the 50% default threshold stays delete + add,
    /// exactly as GitHub shows it.
    private static func pairUnstagedMoves(
        tracked: [ChangedFile],
        untracked: [ChangedFile],
        in repository: Git2Repository,
        below root: URL,
        against base: Git2Tree?,
        context: DiffContext
    ) -> [ChangedFile] {
        // Guarded before anything is read: the common case is no deletions at all, and a working
        // tree can hold hundreds of untracked files.
        let deletions = tracked.filter { $0.change == .deleted }
        guard !deletions.isEmpty, let base else { return tracked + untracked }
        // Only a regular file can hold moved content — a fifo would block forever and a dangling
        // symlink would fail, taking the review down with it.
        let candidates = untracked.filter { isRegularFile($0.path, below: root) }
        guard !candidates.isEmpty else { return tracked + untracked }

        do {
            let finder = try Git2RenameFinder()
            for deletion in deletions {
                guard let content = try base.blob(at: deletion.path) else {
                    // Not a blob — a submodule the tree lost. Without both sides in the same shape
                    // the pairing cannot be trusted, and both halves shown separately is the
                    // honest answer.
                    return tracked + untracked
                }
                try finder.addSource(content, at: deletion.path)
            }
            for candidate in candidates {
                try finder.addTarget(
                    try Data(contentsOf: root.appending(path: candidate.path)),
                    at: candidate.path
                )
            }

            var moves: [ChangedFile] = []
            var pairedSources: Set<String> = []
            var pairedTargets: Set<String> = []
            for rename in try finder.renames(contextLines: context.lines) {
                pairedSources.insert(rename.from)
                pairedTargets.insert(rename.to)
                moves.append(
                    ChangedFile(
                        path: rename.to,
                        change: .renamed(from: rename.from),
                        diff: UnifiedDiff.combine(UnifiedDiff.parse(rename.patch))
                    )
                )
            }

            return tracked.filter { !pairedSources.contains($0.path) }
                + untracked.filter { !pairedTargets.contains($0.path) }
                + moves
        } catch {
            // The pairing is a refinement: without it both halves are still shown, where failing
            // here would make the repository unreviewable.
            return tracked + untracked
        }
    }

    private static func isRegularFile(_ path: String, below root: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(
            atPath: root.appending(path: path).path(percentEncoded: false)
        )
        return attributes?[.type] as? FileAttributeType == .typeRegular
    }

    // MARK: - What is already viewed

    /// What of each path has *not* reached the index yet. No context at all, so each hunk covers
    /// exactly the lines that differ — the boundaries are what the region arithmetic reads.
    ///
    /// One diff for every path at once, restricted by a literal pathspec so a file called
    /// `pages/[id].tsx` cannot pull `pages/i.tsx` into its own answer. The rules the alignments feed
    /// live in `WorkingTreeMarks`, which both working-tree implementations share.
    private static func alignments(
        for paths: [String],
        in repository: Git2Repository
    ) throws -> [String: [DiffHunk]] {
        guard !paths.isEmpty else { return [:] }
        let diff = try repository.diffIndexToWorkingTree(
            Git2DiffOptions(contextLines: 0, paths: paths)
        )
        var patches: [String: String] = [:]
        for (index, delta) in diff.deltas.enumerated() {
            patches[delta.newPath, default: ""] += try diff.patch(at: index)
        }

        var alignments: [String: [DiffHunk]] = [:]
        for path in paths {
            // Absent rather than empty when the answer is unalignable — a binary blob has no lines
            // to align. No alignment means no hunk can be shown as viewed, which is the safe
            // direction.
            guard case let .text(hunks) = UnifiedDiff.combine(UnifiedDiff.parse(patches[path] ?? ""))
            else { continue }
            alignments[path] = hunks
        }
        return alignments
    }

    /// One status read, and the only call that reports `HEAD`, the index and the worktree in one
    /// answer — for content and mode together, which is what makes a hunkless file's mark
    /// derivable (ADR-009).
    private static func status(of repository: Git2Repository) throws -> [String: WorkingTreeStatus] {
        var status: [String: WorkingTreeStatus] = [:]
        for entry in try repository.status() {
            let converted = WorkingTreeStatus(entry)
            // `git status` prints its untracked rows after the changed ones and the review reads
            // the last row for a path, so a file removed from the index but left on disk answers
            // as untracked — which is what says no hunk of it can be viewed.
            if status[converted.path] == nil || converted.kind == .untracked {
                status[converted.path] = converted
            }
        }
        return status
    }
}

extension WorkingTreeStatus {
    /// libgit2's status entry in the vocabulary the mark rules read — the same `XY` pair
    /// `git status --porcelain=v2` prints, taken from the two deltas rather than from its text.
    init(_ entry: Git2StatusEntry) {
        let isUntracked = entry.indexToWorkingTree == .untracked || entry.indexToWorkingTree == .ignored
        self.init(
            path: entry.path,
            originalPath: entry.originalPath,
            kind: entry.isConflicted ? .unmerged : (isUntracked ? .untracked : .tracked),
            // An untracked path has no `HEAD` and no index side to report, which porcelain writes
            // as a `?` row rather than as an `XY` pair.
            index: isUntracked ? "?" : Self.letter(of: entry.headToIndex),
            worktree: isUntracked ? "?" : Self.letter(of: entry.indexToWorkingTree)
        )
    }

    private static func letter(of change: Git2Change?) -> Character {
        switch change {
        case .added: "A"
        case .deleted: "D"
        case .modified: "M"
        case .renamed: "R"
        case .copied: "C"
        case .typeChange: "T"
        case .conflicted: "U"
        case .untracked, .ignored: "?"
        case .unreadable, .unmodified, nil: "."
        }
    }
}
