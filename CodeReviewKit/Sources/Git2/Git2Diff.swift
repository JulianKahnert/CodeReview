import CGit2
import Foundation

/// What a diff says happened to one path — libgit2's `git_delta_t` in Swift.
public enum Git2Change: Equatable, Sendable {
    case unmodified
    case added
    case deleted
    case modified
    case renamed
    case copied
    case ignored
    case untracked
    /// A regular file replaced by a symlink, or by a submodule. Only reported when a diff was
    /// asked for it; by default libgit2 — like `git diff` — splits it into a deletion and an
    /// addition of the same path.
    case typeChange
    case unreadable
    case conflicted

    init(_ raw: git_delta_t) {
        switch raw {
        case GIT_DELTA_ADDED: self = .added
        case GIT_DELTA_DELETED: self = .deleted
        case GIT_DELTA_MODIFIED: self = .modified
        case GIT_DELTA_RENAMED: self = .renamed
        case GIT_DELTA_COPIED: self = .copied
        case GIT_DELTA_IGNORED: self = .ignored
        case GIT_DELTA_UNTRACKED: self = .untracked
        case GIT_DELTA_TYPECHANGE: self = .typeChange
        case GIT_DELTA_UNREADABLE: self = .unreadable
        case GIT_DELTA_CONFLICTED: self = .conflicted
        default: self = .unmodified
        }
    }
}

/// One path's entry in a diff. Both sides always carry a path — for anything but a rename or a
/// copy they are the same one — which is what lets a caller key on the path without a second
/// pairing step, the way a positional zip over `--name-status` and a bulk patch could not.
public struct Git2Delta: Equatable, Sendable {
    public let change: Git2Change
    public let oldPath: String
    public let newPath: String
}

/// What a diff is asked for, kept to the few knobs this app turns.
///
/// Everything absent here is deliberately libgit2's default, which is also git's: no whitespace
/// blindness, no forced text or binary, no external tool, no submodule shortcut.
public struct Git2DiffOptions: Equatable, Sendable {
    /// Unchanged lines either side of a change — `--unified=<n>`.
    public var contextLines: Int
    /// Whether files git is not tracking take part, with their content. Untracked directories are
    /// recursed into, so a wholly new folder arrives as its files rather than as one entry.
    public var includesUntracked: Bool
    /// Restricts the diff to these paths, matched literally rather than as globs — libgit2's
    /// equivalent of git's `:(literal)` magic, so a file called `pages/[id].tsx` cannot pull
    /// `pages/i.tsx` into its diff.
    public var paths: [String]

    public init(contextLines: Int = 3, includesUntracked: Bool = false, paths: [String] = []) {
        self.contextLines = contextLines
        self.includesUntracked = includesUntracked
        self.paths = paths
    }
}

/// A computed diff, and the only owner of its `git_diff`.
public final class Git2Diff {
    let pointer: OpaquePointer
    /// Retained so the diff cannot outlive the repository it reads its blobs from.
    private let repository: Git2Repository

    init(pointer: OpaquePointer, repository: Git2Repository) {
        self.pointer = pointer
        self.repository = repository
    }

    deinit { git_diff_free(pointer) }

    /// Every delta, in the order libgit2 produced them — sorted by path, and for a type change
    /// the deletion before the addition, which is the order `git diff` prints the two sections in.
    public var deltas: [Git2Delta] {
        (0..<git_diff_num_deltas(pointer)).compactMap { index in
            guard let delta = git_diff_get_delta(pointer, index) else { return nil }
            return Git2Delta(
                change: Git2Change(delta.pointee.status),
                oldPath: String(cString: delta.pointee.old_file.path),
                newPath: String(cString: delta.pointee.new_file.path)
            )
        }
    }

    /// Pairs deletions with additions into renames, in place — this *is* git's similarity rule,
    /// the one GitHub's rename display is built on, rather than a reimplementation of it.
    ///
    /// Asked for explicitly rather than through libgit2's `GIT_DIFF_FIND_BY_CONFIG`: reading
    /// `diff.renames` out of whoever's configuration is in scope would make the review's answer
    /// depend on the machine it runs on.
    ///
    /// - Throws: ``Git2Error`` when libgit2 cannot read the blobs it has to compare.
    public func detectRenames() throws {
        var options = git_diff_find_options()
        try check(git_diff_find_options_init(&options, UInt32(GIT_DIFF_FIND_OPTIONS_VERSION)))
        options.flags = GIT_DIFF_FIND_RENAMES.rawValue
        try check(git_diff_find_similar(pointer, &options))
    }

    /// The patch text of one delta, in git's own unified format — so `UnifiedDiff.parse` keeps its
    /// job and its coverage instead of a second parser being written for libgit2's callbacks.
    ///
    /// - Parameter index: A position in ``deltas``.
    /// - Returns: The `diff --git` section for that delta, or `""` when it has none.
    /// - Throws: ``Git2Error`` when the patch cannot be generated.
    public func patch(at index: Int) throws -> String {
        try patchText(of: pointer, at: index)
    }
}

/// One delta's `diff --git` section. Free rather than a method because the rename pairing generates
/// patches from a diff it never wraps in a ``Git2Diff``.
func patchText(of diff: OpaquePointer, at index: Int) throws -> String {
    var patch: OpaquePointer?
    try check(git_patch_from_diff(&patch, diff, index))
    defer { git_patch_free(patch) }
    guard patch != nil else { return "" }

    var buffer = git_buf()
    defer { git_buf_dispose(&buffer) }
    try check(git_patch_to_buf(&buffer, patch))
    return String(gitBuffer: buffer)
}

extension Git2Repository {
    /// `git diff <tree>`: staged and unstaged changes together, which is one diff of the working
    /// tree against `tree`.
    ///
    /// - Parameters:
    ///   - tree: The base to measure from, or `nil` for the empty tree — the no-commits-yet case.
    ///   - options: Context size and pathspec.
    /// - Returns: The diff, before any rename detection.
    /// - Throws: ``Git2Error`` when the working tree cannot be read.
    public func diff(from tree: Git2Tree?, toWorkingTree options: Git2DiffOptions) throws -> Git2Diff {
        try withDiffOptions(options) { diffOptions in
            var diff: OpaquePointer?
            try check(
                git_diff_tree_to_workdir_with_index(&diff, pointer, tree?.pointer, &diffOptions)
            )
            guard let diff else { throw Git2Error.missingResult }
            return Git2Diff(pointer: diff, repository: self)
        }
    }

    /// The working tree against `tree` with the index left out of it entirely.
    ///
    /// Narrower than ``diff(from:toWorkingTree:)`` and needed for exactly one thing: an unmerged
    /// path has no single index entry, so a diff that reads the index has nothing to say about it,
    /// while this one still shows what the conflict left in the file.
    ///
    /// - Parameters:
    ///   - tree: The base to measure from, or `nil` for the empty tree.
    ///   - options: Context size and pathspec.
    /// - Returns: The diff, before any rename detection.
    /// - Throws: ``Git2Error`` when the working tree cannot be read.
    public func diff(from tree: Git2Tree?, toWorkingTreeIgnoringIndex options: Git2DiffOptions) throws -> Git2Diff {
        try withDiffOptions(options) { diffOptions in
            var diff: OpaquePointer?
            try check(git_diff_tree_to_workdir(&diff, pointer, tree?.pointer, &diffOptions))
            guard let diff else { throw Git2Error.missingResult }
            return Git2Diff(pointer: diff, repository: self)
        }
    }

    /// `git diff`: the index against the working tree — what of a path has *not* reached the index
    /// yet, and, with `includesUntracked`, the files git is not tracking at all.
    ///
    /// - Parameter options: Context size, pathspec, and whether untracked files take part.
    /// - Returns: The diff, before any rename detection.
    /// - Throws: ``Git2Error`` when the working tree cannot be read.
    public func diffIndexToWorkingTree(_ options: Git2DiffOptions) throws -> Git2Diff {
        try withDiffOptions(options) { diffOptions in
            var diff: OpaquePointer?
            try check(git_diff_index_to_workdir(&diff, pointer, nil, &diffOptions))
            guard let diff else { throw Git2Error.missingResult }
            return Git2Diff(pointer: diff, repository: self)
        }
    }

    private func withDiffOptions<Result>(
        _ options: Git2DiffOptions,
        _ body: (inout git_diff_options) throws -> Result
    ) throws -> Result {
        var diffOptions = git_diff_options()
        try check(git_diff_options_init(&diffOptions, UInt32(GIT_DIFF_OPTIONS_VERSION)))
        diffOptions.context_lines = UInt32(clamping: options.contextLines)
        var flags = GIT_DIFF_DISABLE_PATHSPEC_MATCH.rawValue
        if options.includesUntracked {
            flags |= GIT_DIFF_INCLUDE_UNTRACKED.rawValue
                | GIT_DIFF_SHOW_UNTRACKED_CONTENT.rawValue
                | GIT_DIFF_RECURSE_UNTRACKED_DIRS.rawValue
        }
        diffOptions.flags = flags

        return try withStringArray(options.paths) { paths in
            diffOptions.pathspec = paths
            return try body(&diffOptions)
        }
    }
}

/// Lends `values` to a C call as a `git_strarray`, freeing the copies afterwards. The callee has
/// to copy anything it keeps — every libgit2 entry point this is used with does.
func withStringArray<Result>(
    _ values: [String],
    _ body: (git_strarray) throws -> Result
) rethrows -> Result {
    var duplicated = values.map { strdup($0) }
    defer { duplicated.forEach { free($0) } }
    return try duplicated.withUnsafeMutableBufferPointer { buffer in
        try body(git_strarray(strings: buffer.baseAddress, count: values.count))
    }
}

extension String {
    /// The bytes libgit2 wrote, decoded leniently rather than failably on purpose: one file in a
    /// legacy encoding would otherwise make a whole repository unreviewable, where a replacement
    /// character costs a single line.
    init(gitBuffer buffer: git_buf) {
        guard let pointer = buffer.ptr, buffer.size > 0 else {
            self = ""
            return
        }
        let bytes = UnsafeRawBufferPointer(start: pointer, count: buffer.size)
        // swiftlint:disable:next optional_data_string_conversion
        self = String(decoding: bytes, as: UTF8.self)
    }
}
