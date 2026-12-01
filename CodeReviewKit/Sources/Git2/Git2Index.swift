import CGit2
import Foundation

/// One path's entry in the index or in a tree: what git records for it, and nothing about how it
/// got there. The id is hex rather than a `git_oid` so no raw pointer escapes this target.
public struct Git2Entry: Equatable, Sendable {
    public let path: String
    /// git's own file mode — `0o100644`, `0o100755`, `0o120000` for a symlink, `0o160000` for a
    /// submodule. Octal because that is the only spelling git itself uses for it.
    public let mode: UInt32
    /// The blob, or for a submodule the commit, the entry points at.
    public let id: String

    public init(path: String, mode: UInt32, id: String) {
        self.path = path
        self.mode = mode
        self.id = id
    }
}

/// The index file changed on disk after it was read, so the snapshot in memory describes an index
/// that no longer exists.
///
/// A mark is a read-modify-write with the whole splice in between, and `git_index_write` takes
/// `index.lock` for the write alone — it compares nothing. Writing the stale snapshot would
/// silently undo a `git add` run in a terminal meanwhile, which is the interoperation ADR-009
/// promises, so the write refuses instead — and a refused write is the one thing a
/// checkbox can survive (ADR-009).
public struct Git2StaleIndexError: Error, Equatable, LocalizedError {
    public var errorDescription: String? { "something else wrote the index while the mark was being prepared." }
}

/// The index, and the only owner of its `git_index`.
///
/// A class for the same reason `Git2Repository` is one: the pointee has to be freed exactly once,
/// and libgit2 objects belong to one thread at a time. Nothing here writes to disk until
/// ``write()`` is called, so a mark that refuses part way through leaves the index file untouched —
/// which is the invariant a checkbox depends on (ADR-009).
public final class Git2Index {
    let pointer: OpaquePointer
    /// Retained so the index cannot outlive the repository whose object database backs it.
    private let repository: Git2Repository
    /// The index file as it was the moment this snapshot was read, and what ``write()`` holds the
    /// file against. `nil` for an index with no file behind it, and for one not written yet.
    private let readIdentity: FileIdentity?

    init(pointer: OpaquePointer, repository: Git2Repository) {
        self.pointer = pointer
        self.repository = repository
        readIdentity = FileIdentity(atPath: git_index_path(pointer))
    }

    deinit { git_index_free(pointer) }

    /// Whether the index holds no entries at all — the unborn-branch case's own "nothing staged",
    /// where there is no `HEAD` tree to compare `writeTree()`'s answer against.
    public var isEmpty: Bool {
        git_index_entrycount(pointer) == 0
    }

    /// The stage-0 entry for `path`, or `nil` when the index holds none — an untracked file, or the
    /// new side of a move nothing has staged yet.
    public func entry(at path: String) -> Git2Entry? {
        guard let entry = git_index_get_bypath(pointer, path, GIT_INDEX_STAGE_NORMAL.rawValue)?.pointee
        else { return nil }
        return Git2Entry(path: path, mode: entry.mode, id: String(oid: entry.id))
    }

    /// Whether `path` is an unmerged path — one with the three stages a conflict leaves instead of a
    /// single entry.
    public func hasConflict(at path: String) -> Bool {
        var ancestor: UnsafePointer<git_index_entry>?
        var ours: UnsafePointer<git_index_entry>?
        var theirs: UnsafePointer<git_index_entry>?
        let status = git_index_conflict_get(&ancestor, &ours, &theirs, pointer, path)
        // Not an error worth propagating: absence *is* the answer, and any other failure means the
        // conflict cannot be confirmed — which the caller reads the same way as "no conflict" and
        // then fails on its own terms.
        return status == 0
    }

    /// Records `entry` at stage 0, replacing whatever the index held for its path.
    ///
    /// The stat fields stay zero, exactly as `git update-index --cacheinfo` leaves them: the entry
    /// names a blob rather than a file on disk, so there is no `lstat` for it to agree with.
    ///
    /// - Throws: ``Git2Error`` when libgit2 refuses the mode or the path.
    public func add(_ entry: Git2Entry) throws {
        var raw = git_index_entry()
        raw.mode = entry.mode
        try check(git_oid_fromstr(&raw.id, entry.id))
        try entry.path.withCString { path in
            raw.path = path
            try check(git_index_add(pointer, &raw))
        }
    }

    /// `git add` for one path: records the file as it is on disk — its content, its mode bit, a
    /// symlink as the path it names, a submodule as the commit it stands at.
    ///
    /// Deliberately not used for anything a filter would touch: libgit2 runs no external filter, so
    /// a path whose content git would clean through one has to be refused before it reaches here
    /// (issue #48).
    ///
    /// - Throws: ``Git2Error`` when the file cannot be read.
    public func addFromWorkingTree(_ path: String) throws {
        try check(git_index_add_bypath(pointer, path))
    }

    /// Removes the index entry for `path`, whether or not the file is still on disk — `git
    /// update-index --force-remove`, which is what records the old half of a move.
    ///
    /// - Throws: ``Git2Error`` when the index cannot be modified.
    public func remove(_ path: String) throws {
        try check(git_index_remove_bypath(pointer, path))
    }

    /// Writes the index file. The one call in this type that touches the disk.
    ///
    /// Refuses when the file is no longer the one this snapshot was read from: the guard is here
    /// rather than at the call sites because there is no caller for whom clobbering a concurrent
    /// `git add` would be right. It narrows the window to the microseconds between the check and
    /// `index.lock` — libgit2 offers no way to hold that lock across the read — where the mark's
    /// own splice leaves it open for as long as the splice takes.
    ///
    /// - Throws: ``Git2StaleIndexError`` when something else wrote the index meanwhile, and
    ///   ``Git2Error`` when the lock cannot be taken or the write fails.
    public func write() throws {
        guard FileIdentity(atPath: git_index_path(pointer)) == readIdentity else {
            throw Git2StaleIndexError()
        }
        try check(git_index_write(pointer))
    }

    /// Writes the index's own content as a tree object — `git write-tree`, the first half of a
    /// commit. Does not touch the index file itself; ``write()`` is a separate call for that.
    ///
    /// - Throws: ``Git2Error`` when the index holds a conflicted path, which cannot become a tree.
    public func writeTree() throws -> String {
        var oid = git_oid()
        try check(git_index_write_tree(&oid, pointer))
        return String(oid: oid)
    }
}

/// Which file a path stood for, and when it last changed.
///
/// git replaces the index by renaming a fresh file over it, so the inode alone catches a
/// concurrent `git add`; the size and the modification time catch a writer that edits in place.
private struct FileIdentity: Equatable {
    let device: Int
    let inode: UInt64
    let size: Int
    let seconds: Int
    let nanoseconds: Int

    /// `nil` when there is no file — an in-memory index has no path at all, and a repository
    /// that has staged nothing yet has no index file. Both compare equal to themselves and to
    /// nothing else, so a file appearing where there was none still refuses the write.
    init?(atPath path: UnsafePointer<CChar>?) {
        guard let path else { return nil }
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        device = Int(info.st_dev)
        inode = UInt64(info.st_ino)
        size = Int(info.st_size)
        seconds = info.st_mtimespec.tv_sec
        nanoseconds = info.st_mtimespec.tv_nsec
    }
}

extension Git2Repository {
    /// The repository's index, read from disk.
    ///
    /// - Throws: ``Git2Error`` when the index cannot be opened or parsed.
    public func index() throws -> Git2Index {
        var pointer: OpaquePointer?
        try check(git_repository_index(&pointer, self.pointer))
        guard let pointer else { throw Git2Error.missingResult }
        return Git2Index(pointer: pointer, repository: self)
    }

    /// The bytes of a blob by its id — `git cat-file blob <oid>` without the subprocess.
    ///
    /// - Parameter id: A hex object id, as ``Git2Entry`` reports it.
    /// - Returns: The blob's raw content.
    /// - Throws: ``Git2Error`` when the id names nothing, or names something that is not a blob.
    public func blob(withID id: String) throws -> Data {
        var oid = git_oid()
        try check(git_oid_fromstr(&oid, id))
        var blob: OpaquePointer?
        try check(git_blob_lookup(&blob, pointer, &oid))
        defer { git_blob_free(blob) }
        guard let content = git_blob_rawcontent(blob) else { return Data() }
        return Data(bytes: content, count: Int(git_blob_rawsize(blob)))
    }

    /// Writes `content` into the object database exactly as given and answers its id.
    ///
    /// Raw on purpose: the content a mark writes is spliced out of blobs the object database
    /// already holds, so it is in its stored form already — see ``cleaned(_:at:)`` for the one
    /// place where a filter still has to run.
    ///
    /// - Returns: The new blob's hex id, which is the existing one when the content is unchanged.
    /// - Throws: ``Git2Error`` when the object database refuses the write.
    public func writeBlob(_ content: Data) throws -> String {
        var oid = git_oid()
        try withBytes(content) { bytes, count in
            try check(git_blob_create_from_buffer(&oid, pointer, bytes, count))
        }
        return String(oid: oid)
    }

    /// The id `content` would get as a blob, without writing anything — `git hash-object` with no `-w`.
    ///
    /// - Throws: ``Git2Error`` when libgit2 cannot hash the bytes.
    public func hashBlob(_ content: Data) throws -> String {
        var oid = git_oid()
        try withBytes(content) { bytes, count in
            try check(git_odb_hash(&oid, bytes, count, GIT_OBJECT_BLOB))
        }
        return String(oid: oid)
    }

    /// The name of the `filter` attribute in force for `path`, or `nil` when the path has none.
    ///
    /// This is what tells an LFS-tracked path from an ordinary one. libgit2 registers drivers for
    /// `crlf` and `ident` and for nothing else, so a path that names any *other* filter would pass
    /// through unfiltered — writing a file's bytes where a pointer belongs, which is corruption
    /// rather than degradation (issue #48). The answer is the attribute rather than a loaded filter
    /// list on purpose: `git_filter_list_load` silently omits the driver it cannot run, so the list
    /// is empty in exactly the case that has to be caught.
    ///
    /// Deliberately *without* `GIT_ATTR_CHECK_NO_SYSTEM`: that flag drops only the system
    /// attributes file, which `git_filter_list_load` in ``cleaned(_:at:)`` would go on reading —
    /// a filter this call could not see and that one honours is precisely the hole ADR-007
    /// closes. The two read the same files instead, and the pinned search paths (ADR-007)
    /// put that file out of both their reach at once.
    ///
    /// - Parameter path: A path relative to the working tree's root.
    /// - Returns: The filter's name, or `nil` when the attribute is unset, `true` or `false`.
    /// - Throws: ``Git2Error`` when the attribute files cannot be read.
    public func filterName(for path: String) throws -> String? {
        var value: UnsafePointer<CChar>?
        try check(git_attr_get(&value, pointer, UInt32(GIT_ATTR_CHECK_FILE_THEN_INDEX), path, "filter"))
        guard let value, git_attr_value(value) == GIT_ATTR_VALUE_STRING else { return nil }
        return String(cString: value)
    }

    /// `content` as git would store it for `path` — `git hash-object --path` without the write.
    ///
    /// Only the filters libgit2 has a driver for run here, which is the whole of the built-in set:
    /// line endings and `$Id$`. A path behind any other filter never reaches this call, because
    /// ``filterName(for:)`` refuses it first.
    ///
    /// - Returns: The filtered bytes, or `content` itself when no filter applies to the path.
    /// - Throws: ``Git2Error`` when the filters cannot be loaded or applied.
    public func cleaned(_ content: Data, at path: String) throws -> Data {
        var filters: OpaquePointer?
        try check(git_filter_list_load(&filters, pointer, nil, path, GIT_FILTER_TO_ODB, GIT_FILTER_DEFAULT.rawValue))
        guard let filters else { return content }
        defer { git_filter_list_free(filters) }

        var buffer = git_buf()
        defer { git_buf_dispose(&buffer) }
        try withBytes(content) { bytes, count in
            try check(
                git_filter_list_apply_to_buffer(
                    &buffer,
                    filters,
                    bytes?.assumingMemoryBound(to: CChar.self),
                    count
                )
            )
        }
        guard let filtered = buffer.ptr, buffer.size > 0 else { return Data() }
        return Data(bytes: filtered, count: buffer.size)
    }
}

/// Lends `data` to a C call as a pointer and a length. An empty `Data` has no base address at all,
/// and libgit2 is handed a pointer it may read no bytes from rather than a null it would trust.
@discardableResult
func withBytes<Result>(
    _ data: Data,
    _ body: (UnsafeRawPointer?, Int) throws -> Result
) rethrows -> Result {
    var bytes = [UInt8](data)
    if bytes.isEmpty {
        bytes = [0]
    }
    return try bytes.withUnsafeBytes { try body($0.baseAddress, data.count) }
}

extension Git2Tree {
    /// What the tree records at `path` — the blob's id and its mode — or `nil` when it holds
    /// nothing there.
    ///
    /// This is the half of `git reset <tree> -- <path>` that says what to put back; the absence is
    /// the other half, which says to remove the entry instead.
    ///
    /// - Parameter path: A path relative to the tree's own root.
    /// - Returns: The entry, or `nil` when the path is absent.
    /// - Throws: ``Git2Error`` when libgit2 refuses the lookup for any reason but absence.
    public func entry(at path: String) throws -> Git2Entry? {
        var entry: OpaquePointer?
        do {
            try check(git_tree_entry_bypath(&entry, pointer, path))
        } catch let error as Git2Error where error.isNotFound {
            return nil
        }
        defer { git_tree_entry_free(entry) }
        guard let id = git_tree_entry_id(entry) else { return nil }
        return Git2Entry(
            path: path,
            mode: UInt32(git_tree_entry_filemode(entry).rawValue),
            id: String(oid: id.pointee)
        )
    }
}
