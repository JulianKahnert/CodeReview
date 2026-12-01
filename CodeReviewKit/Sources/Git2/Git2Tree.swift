import CGit2
import Foundation

/// A tree object, and the only owner of its `git_tree`.
///
/// A class for the same reason `Git2Repository` is one: the pointee has to be freed exactly once,
/// and libgit2 objects belong to one thread at a time.
public final class Git2Tree {
    let pointer: OpaquePointer
    /// Retained so the tree cannot outlive the repository whose object database backs it.
    private let repository: Git2Repository

    init(pointer: OpaquePointer, repository: Git2Repository) {
        self.pointer = pointer
        self.repository = repository
    }

    deinit { git_tree_free(pointer) }

    /// This tree's own object id — what `Git2Index.writeTree()` compares against to tell an
    /// empty commit (nothing newly staged) from one with something to write.
    public var id: String {
        guard let oid = git_tree_id(pointer) else { return "" }
        return String(oid: oid.pointee)
    }

    /// The bytes of the blob at `path`, or `nil` when the tree holds no blob there.
    ///
    /// This is `git cat-file blob <tree>:<path>` without the subprocess, and it answers in `Data`
    /// rather than in a `String`: the file behind a path can be binary, and a string round trip
    /// would corrupt it.
    ///
    /// - Parameter path: A path relative to the tree's own root.
    /// - Returns: The blob's raw content, or `nil` when the path is absent or is not a blob.
    /// - Throws: ``Git2Error`` when libgit2 refuses the lookup for any reason but absence.
    public func blob(at path: String) throws -> Data? {
        var entry: OpaquePointer?
        do {
            try check(git_tree_entry_bypath(&entry, pointer, path))
        } catch let error as Git2Error where error.isNotFound {
            return nil
        }
        defer { git_tree_entry_free(entry) }
        guard git_tree_entry_type(entry) == GIT_OBJECT_BLOB else { return nil }

        var object: OpaquePointer?
        try check(git_tree_entry_to_object(&object, repository.pointer, entry))
        defer { git_object_free(object) }
        guard let content = git_blob_rawcontent(object) else { return Data() }
        return Data(bytes: content, count: Int(git_blob_rawsize(object)))
    }
}

extension Git2Repository {
    /// The tree `HEAD` points at, or `nil` in a repository with no commits yet.
    ///
    /// `nil` is not a failure and not a sentinel to be replaced later: every diff call below takes
    /// an optional tree and reads `nil` as the empty tree, which is exactly what makes a freshly
    /// scaffolded project's staged files read as additions instead of as a raw git error.
    ///
    /// - Returns: `HEAD`'s tree, or `nil` before the first commit.
    /// - Throws: ``Git2Error`` when `HEAD` exists but cannot be resolved.
    public func headTree() throws -> Git2Tree? {
        guard !isHeadUnborn else { return nil }
        var reference: OpaquePointer?
        do {
            try check(git_repository_head(&reference, pointer))
        } catch let error as Git2Error where error.isNotFound {
            return nil
        }
        defer { git_reference_free(reference) }

        var commit: OpaquePointer?
        try check(git_reference_peel(&commit, reference, GIT_OBJECT_COMMIT))
        defer { git_object_free(commit) }

        var tree: OpaquePointer?
        try check(git_commit_tree(&tree, commit))
        guard let tree else { throw Git2Error.missingResult }
        return Git2Tree(pointer: tree, repository: self)
    }
}
