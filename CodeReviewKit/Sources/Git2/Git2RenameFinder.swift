import CGit2
import Foundation

/// One pairing: where the content came from, where it went, and what changed on the way.
public struct Git2Rename: Equatable, Sendable {
    public let from: String
    public let to: String
    /// The patch text of the pair, empty when the content is byte-identical.
    public let patch: String
}

/// Pairs content that git cannot pair in place — a file deleted from the tree against a file git
/// is not tracking yet, which is what a move made with `mv` rather than `git mv` looks like.
///
/// Rename detection runs inside a diff, and an untracked file never appears in one. Both sides are
/// therefore built as trees of their own and diffed against each other, so git's own similarity
/// rule decides the pairing — the rule GitHub's rename display is built on — rather than a
/// reimplementation of it.
///
/// The trees live in a **mempack object database inside a repository with no backing store at
/// all**: no working directory, no configuration, no object directory. Every blob written here is
/// queued in memory and is discarded with this object, so rendering a move cannot leave a single
/// loose object behind in the repository under review. That is the whole reason this type exists
/// rather than a pair of throwaway directories on disk.
public final class Git2RenameFinder {
    /// The C handles, built together so a failure part-way frees what it already made. A class
    /// initializer may not throw before its stored properties are set, which is why they arrive
    /// as one value rather than one by one.
    private struct Handles {
        let repository: OpaquePointer
        let mempack: UnsafeMutablePointer<git_odb_backend>
        let source: OpaquePointer
        let target: OpaquePointer
    }

    private let handles: Handles

    public init() throws {
        handles = try Self.makeHandles()
    }

    deinit {
        git_index_free(handles.source)
        git_index_free(handles.target)
        // The mempack backend belongs to the object database, which belongs to the repository:
        // freeing the repository frees both, and the queued blobs with them.
        git_repository_free(handles.repository)
    }

    /// How many objects the in-memory store holds. Nothing else can see them, which is what a test
    /// counting the repository's own objects asserts from the other side.
    public var storedObjectCount: Int {
        var count = 0
        guard git_mempack_object_count(&count, handles.mempack) == 0 else { return 0 }
        return count
    }

    /// Adds content to the side the pairing looks *from* — a path the tree under review lost.
    ///
    /// - Parameters:
    ///   - content: The bytes as they were, which may be binary.
    ///   - path: The repository-relative path they were at.
    /// - Throws: ``Git2Error`` when the blob or the index entry is refused.
    public func addSource(_ content: Data, at path: String) throws {
        try add(content, at: path, to: handles.source)
    }

    /// Adds content to the side the pairing looks *to* — a path git is not tracking yet.
    ///
    /// - Parameters:
    ///   - content: The bytes on disk, which may be binary.
    ///   - path: The repository-relative path they are at.
    /// - Throws: ``Git2Error`` when the blob or the index entry is refused.
    public func addTarget(_ content: Data, at path: String) throws {
        try add(content, at: path, to: handles.target)
    }

    /// Every pairing git's similarity rule finds between the two sides.
    ///
    /// A pure move pairs with an empty patch, a move with edits carries only those edits, and a
    /// file rewritten past the 50% default threshold is not paired at all — which leaves it as the
    /// deletion and the addition it already was.
    ///
    /// - Parameter contextLines: Unchanged lines either side of a change, as the review asked for.
    /// - Returns: One entry per pairing, in libgit2's delta order.
    /// - Throws: ``Git2Error`` when a tree cannot be written or a patch cannot be generated.
    public func renames(contextLines: Int) throws -> [Git2Rename] {
        let source = try tree(of: handles.source)
        defer { git_tree_free(source) }
        let target = try tree(of: handles.target)
        defer { git_tree_free(target) }

        var options = git_diff_options()
        try check(git_diff_options_init(&options, UInt32(GIT_DIFF_OPTIONS_VERSION)))
        options.context_lines = UInt32(clamping: contextLines)

        var diff: OpaquePointer?
        try check(git_diff_tree_to_tree(&diff, handles.repository, source, target, &options))
        defer { git_diff_free(diff) }
        guard let diff else { throw Git2Error.missingResult }

        var find = git_diff_find_options()
        try check(git_diff_find_options_init(&find, UInt32(GIT_DIFF_FIND_OPTIONS_VERSION)))
        find.flags = GIT_DIFF_FIND_RENAMES.rawValue
        try check(git_diff_find_similar(diff, &find))

        return try (0..<git_diff_num_deltas(diff)).compactMap { index in
            guard let delta = git_diff_get_delta(diff, index),
                  Git2Change(delta.pointee.status) == .renamed
            else { return nil }
            // A pure move has nothing to show, and saying so as an empty patch matters for a
            // binary file: libgit2 would otherwise announce "Binary files … differ" about two
            // sides that do not differ, and the move would render as an unreadable blob rather
            // than as the content-free rename it is.
            var old = delta.pointee.old_file.id
            var new = delta.pointee.new_file.id
            let isUnchanged = git_oid_equal(&old, &new) == 1
            return Git2Rename(
                from: String(cString: delta.pointee.old_file.path),
                to: String(cString: delta.pointee.new_file.path),
                patch: isUnchanged ? "" : try patchText(of: diff, at: index)
            )
        }
    }

    // MARK: - The in-memory repository

    private func add(_ content: Data, at path: String, to index: OpaquePointer) throws {
        var id = git_oid()
        // Through `withBytes` for the reason it exists: an empty file — `mv empty.txt other/`
        // pairs two of them — has no base address, and libgit2 must not be handed a null.
        try withBytes(content) { bytes, count in
            try check(git_blob_create_from_buffer(&id, handles.repository, bytes, count))
        }
        try path.withCString { cPath in
            var entry = git_index_entry()
            entry.path = cPath
            // Every entry is a plain file whatever it was on disk: this side compares content, and
            // a mode difference between the two sides would only add a header no hunk comes from.
            entry.mode = 0o100_644
            entry.id = id
            try check(git_index_add(index, &entry))
        }
    }

    private func tree(of index: OpaquePointer) throws -> OpaquePointer {
        var id = git_oid()
        try check(git_index_write_tree_to(&id, index, handles.repository))
        var tree: OpaquePointer?
        try check(git_tree_lookup(&tree, handles.repository, &id))
        guard let tree else { throw Git2Error.missingResult }
        return tree
    }

    private static func makeHandles() throws -> Handles {
        guard Git2Runtime.isReady else { throw Git2Error.unavailable }

        var repository: OpaquePointer?
        try check(git_repository_new(&repository))
        guard let repository else { throw Git2Error.missingResult }
        var adopted = false
        defer { if !adopted { git_repository_free(repository) } }

        // An empty configuration, written before anything can ask for one: a repository that
        // loaded the machine's `~/.gitconfig` would make this pairing depend on whoever runs it.
        var configuration: OpaquePointer?
        try check(git_config_new(&configuration))
        try check(git_repository_set_config(repository, configuration))
        git_config_free(configuration)

        var odb: OpaquePointer?
        try check(git_odb_new(&odb))
        guard let odb else { throw Git2Error.missingResult }
        var backend: UnsafeMutablePointer<git_odb_backend>?
        do {
            try check(git_mempack_new(&backend))
            guard let backend else { throw Git2Error.missingResult }
            do {
                // The object database takes ownership of the backend, and the repository of the
                // database — so the one `git_repository_free` in `deinit` releases all three.
                try check(git_odb_add_backend(odb, backend, 999))
            } catch {
                // Ownership passes only on success, so a refused backend is still this
                // function's to free — `git_odb_free` below would not reach it.
                backend.pointee.free?(backend)
                throw error
            }
            try check(git_repository_set_odb(repository, odb))
        } catch {
            git_odb_free(odb)
            throw error
        }
        git_odb_free(odb)
        guard let backend else { throw Git2Error.missingResult }

        var source: OpaquePointer?
        try check(git_index_new(&source))
        guard let source else { throw Git2Error.missingResult }
        var target: OpaquePointer?
        do {
            try check(git_index_new(&target))
        } catch {
            git_index_free(source)
            throw error
        }
        guard let target else {
            git_index_free(source)
            throw Git2Error.missingResult
        }

        adopted = true
        return Handles(repository: repository, mempack: backend, source: source, target: target)
    }
}
