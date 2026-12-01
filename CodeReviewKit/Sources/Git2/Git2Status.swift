import CGit2
import Foundation

/// One path as `git status` sees it: how `HEAD` differs from the index, and how the index differs
/// from the working tree. Both halves in one answer is the whole point — a mark is derived from
/// whether the index already holds a file, and that needs both sides at once.
public struct Git2StatusEntry: Equatable, Sendable {
    /// The path on the newest side that has one.
    public let path: String
    /// The rename or copy source, on whichever side was paired.
    public let originalPath: String?
    /// `HEAD` against the index — git's `X`. `nil` means nothing of the path is staged.
    public let headToIndex: Git2Change?
    /// The index against the working tree — git's `Y`. `nil` means the two agree entirely.
    public let indexToWorkingTree: Git2Change?
    /// An unmerged path. It has no single base, which is why marking one is refused rather than
    /// guessed at.
    public let isConflicted: Bool
}

extension Git2Repository {
    /// One status read, reporting `HEAD`, the index and the working tree together.
    ///
    /// Asked for exactly what `git status` reports by default: untracked files are included but
    /// untracked *directories* are not recursed into — a wholly new folder is one entry, as git
    /// prints it — ignored files stay out, and renames are detected on both sides.
    ///
    /// Nothing here writes: libgit2 refreshes the index in memory, and the flag that would flush
    /// that back to disk is deliberately not set.
    ///
    /// Neither half of the rename detection can be turned off by configuration, which is what
    /// ADR-007 asks of every answer the review renders: libgit2 reads no `status.renames`
    /// at all, and it consults `diff.renames` only when the find options carry none of the
    /// `GIT_DIFF_FIND_*` flags — where status always passes `GIT_DIFF_FIND_FOR_UNTRACKED`.
    ///
    /// - Returns: One entry per path git has something to say about.
    /// - Throws: ``Git2Error`` when the index or the working tree cannot be read.
    public func status() throws -> [Git2StatusEntry] {
        var options = git_status_options()
        try check(git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)))
        options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR
        options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED.rawValue
            | GIT_STATUS_OPT_RENAMES_HEAD_TO_INDEX.rawValue
            | GIT_STATUS_OPT_RENAMES_INDEX_TO_WORKDIR.rawValue

        var list: OpaquePointer?
        try check(git_status_list_new(&list, pointer, &options))
        defer { git_status_list_free(list) }

        return (0..<git_status_list_entrycount(list)).compactMap { index in
            guard let entry = git_status_byindex(list, index)?.pointee else { return nil }
            let head = entry.head_to_index?.pointee
            let workdir = entry.index_to_workdir?.pointee
            guard let path = [workdir?.new_file.path, head?.new_file.path]
                .compactMap(\.self)
                .first
                .map({ String(cString: $0) })
            else { return nil }

            return Git2StatusEntry(
                path: path,
                originalPath: Self.renameSource(of: head) ?? Self.renameSource(of: workdir),
                headToIndex: head.map { Git2Change($0.status) },
                indexToWorkingTree: workdir.map { Git2Change($0.status) },
                isConflicted: entry.status.rawValue & GIT_STATUS_CONFLICTED.rawValue != 0
            )
        }
    }

    private static func renameSource(of delta: git_diff_delta?) -> String? {
        guard let delta, Git2Change(delta.status) == .renamed || Git2Change(delta.status) == .copied,
              let path = delta.old_file.path
        else { return nil }
        return String(cString: path)
    }
}
