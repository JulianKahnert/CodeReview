import CGit2
import CGit2Settings
import Foundation

/// libgit2's own failure, carried across the C boundary with the message it set.
///
/// The message has to be read immediately: `git_error_last` returns thread-local storage that the
/// next call overwrites, so anything that lets a `git_` call happen first reports the wrong error.
public struct Git2Error: Error, Equatable, LocalizedError {
    public let code: Int32
    public let klass: Int32
    public let message: String

    public var errorDescription: String? { message }

    /// Whether libgit2 said "there is nothing here" rather than "this went wrong" — the one code
    /// callers routinely branch on instead of propagating.
    public var isNotFound: Bool { code == GIT_ENOTFOUND.rawValue }

    static func last(code: Int32) -> Self {
        guard let error = git_error_last() else {
            return Self(code: code, klass: 0, message: "libgit2 failed with status \(code).")
        }
        return Self(
            code: code,
            klass: error.pointee.klass,
            message: String(cString: error.pointee.message)
        )
    }

    /// libgit2 answered success and handed back nothing — unreachable, and deliberately *not*
    /// ``last(code:)``: nothing failed, so `git_error_last` would report whatever went wrong
    /// earlier on this thread, which is exactly what this type's own contract forbids.
    static let missingResult = Self(code: -1, klass: 0, message: "libgit2 reported success without a result.")

    /// The library never came up, so nothing can be read. Its own message belongs to whatever
    /// failed at initialisation, on whichever thread that was, and is long gone by now.
    static let unavailable = Self(code: -1, klass: 0, message: "libgit2 could not be initialised.")
}

/// The library's one-time setup. `git_libgit2_init` is refcounted and this never shuts down: the
/// process outlives every review it opens, so there is no point at which a matching
/// `git_libgit2_shutdown` would be correct rather than merely symmetrical.
enum Git2Runtime {
    /// Everything that lives outside the repository: the system, XDG and global levels, which
    /// libgit2 searches for `gitconfig`, `ignore` and `attributes` alike.
    private static var externalLevels: [git_config_level_t] {
        [GIT_CONFIG_LEVEL_SYSTEM, GIT_CONFIG_LEVEL_XDG, GIT_CONFIG_LEVEL_GLOBAL]
    }

    static let isReady: Bool = {
        guard git_libgit2_init() >= 0 else { return false }
        // Pinned to nowhere, once, before anything opens a repository: the review's answer must
        // not depend on the machine's git configuration (ADR-007), and under the sandbox
        // libgit2 takes the *real* home from the passwd entry rather than from `$HOME`, so an
        // unpinned search reaches for files the container denies it.
        return externalLevels.allSatisfy { cgit2_set_search_path($0.rawValue, "") >= 0 }
    }()

    /// Where libgit2 would look outside the repository, read back from libgit2 itself — the only
    /// thing that can hold the pin above in place.
    static var externalSearchPaths: [String] {
        externalLevels.map { level in
            var buffer = git_buf()
            defer { git_buf_dispose(&buffer) }
            guard cgit2_get_search_path(level.rawValue, &buffer) >= 0 else { return "" }
            return String(gitBuffer: buffer)
        }
    }
}

/// Turns libgit2's `int` return into a Swift error, reading the message before anything else can
/// overwrite it.
@discardableResult
func check(_ status: Int32) throws -> Int32 {
    guard status < 0 else { return status }
    throw Git2Error.last(code: status)
}

/// An open repository, and the only owner of its `git_repository`.
///
/// A class rather than a struct because the pointee has to be freed exactly once, and deliberately
/// not `Sendable`: libgit2 objects belong to one thread at a time, so the type must not be able to
/// cross an isolation boundary by accident.
public final class Git2Repository {
    let pointer: OpaquePointer

    private init(pointer: OpaquePointer) {
        self.pointer = pointer
    }

    deinit { git_repository_free(pointer) }

    /// Opens the repository at exactly this path — no walking upward.
    public static func open(at url: URL) throws -> Git2Repository {
        guard Git2Runtime.isReady else { throw Git2Error.unavailable }
        var pointer: OpaquePointer?
        try check(git_repository_open(&pointer, url.path(percentEncoded: false)))
        guard let pointer else { throw Git2Error.missingResult }
        return Git2Repository(pointer: pointer)
    }

    /// Creates a repository at exactly this path, with `HEAD` on `initialBranch` — named
    /// explicitly, since `init.defaultBranch` reads a gitconfig key ADR-007 leaves unset.
    public static func initialize(at url: URL, initialBranch: String) throws -> Git2Repository {
        guard Git2Runtime.isReady else { throw Git2Error.unavailable }
        var options = git_repository_init_options()
        try check(git_repository_init_options_init(&options, UInt32(GIT_REPOSITORY_INIT_OPTIONS_VERSION)))
        options.flags = GIT_REPOSITORY_INIT_MKPATH.rawValue
        var pointer: OpaquePointer?
        try initialBranch.withCString { branch in
            options.initial_head = branch
            try check(git_repository_init_ext(&pointer, url.path(percentEncoded: false), &options))
        }
        guard let pointer else { throw Git2Error.missingResult }
        return Git2Repository(pointer: pointer)
    }

    /// Finds the repository that contains this path and opens it — `rev-parse --show-toplevel`'s
    /// job, done without asking a subprocess.
    public static func discover(from url: URL) throws -> Git2Repository {
        guard Git2Runtime.isReady else { throw Git2Error.unavailable }
        var found = git_buf()
        defer { git_buf_dispose(&found) }
        try check(git_repository_discover(&found, url.path(percentEncoded: false), 0, nil))
        var pointer: OpaquePointer?
        try check(git_repository_open(&pointer, found.ptr))
        guard let pointer else { throw Git2Error.missingResult }
        return Git2Repository(pointer: pointer)
    }

    /// The working tree's root, resolved and with the trailing slash libgit2 appends removed, so it
    /// compares equal to the URLs the rest of the app builds.
    public var workdir: URL? {
        guard let path = git_repository_workdir(pointer) else { return nil }
        return URL(filePath: String(cString: path), directoryHint: .isDirectory)
            .standardizedFileURL
    }

    /// True before the first commit, when `HEAD` names a branch that does not exist yet — the case
    /// every diff against `HEAD` has to answer for separately.
    public var isHeadUnborn: Bool { git_repository_head_unborn(pointer) == 1 }

    public var isBare: Bool { git_repository_is_bare(pointer) == 1 }

    /// The branch `HEAD` is on — `rev-parse --abbrev-ref HEAD`'s answer — or `nil` on a detached
    /// head and before the first commit, where there is no branch to name.
    public func currentBranch() throws -> String? {
        guard !isHeadUnborn, git_repository_head_detached(pointer) != 1 else { return nil }
        var reference: OpaquePointer?
        do {
            try check(git_repository_head(&reference, pointer))
        } catch let error as Git2Error where error.isNotFound {
            return nil
        }
        defer { git_reference_free(reference) }
        guard let shorthand = git_reference_shorthand(reference) else { return nil }
        return String(cString: shorthand)
    }

    /// `user.name`/`user.email` from this repository's own config — the SYSTEM/XDG/GLOBAL levels
    /// the search-path pin already shuts out (ADR-007), so what is left is the local file alone,
    /// resolved correctly for a worktree or a bare checkout the way a hand-built path could not be.
    public func localIdentity() throws -> Git2Signature? {
        var config: OpaquePointer?
        try check(git_repository_config(&config, pointer))
        defer { git_config_free(config) }
        return try Git2Config.identity(reading: config)
    }

    /// A remote's fetch URL, or `nil` when the repository has no remote by that name — which is
    /// what an unpushed clone and a bare checkout both look like.
    public func remoteURL(named name: String) throws -> String? {
        var remote: OpaquePointer?
        do {
            try check(git_remote_lookup(&remote, pointer, name))
        } catch let error as Git2Error where error.isNotFound {
            return nil
        }
        defer { git_remote_free(remote) }
        guard let url = git_remote_url(remote) else { return nil }
        return String(cString: url)
    }

    /// The commit `HEAD` resolves to, or `nil` in a repository with no commits yet.
    public func headCommitID() throws -> String? {
        guard !isHeadUnborn else { return nil }
        var reference: OpaquePointer?
        do {
            try check(git_repository_head(&reference, pointer))
        } catch let error as Git2Error where error.isNotFound {
            return nil
        }
        defer { git_reference_free(reference) }
        guard let oid = git_reference_target(reference) else { return nil }
        return String(oid: oid.pointee)
    }

    /// Commits `tree` onto `HEAD` — `git commit`'s second half, after `Git2Index.writeTree()`.
    /// The unborn-branch case (this repository's first commit) is handled here rather than
    /// pushed onto the caller: no parent, and `HEAD` is created rather than moved.
    ///
    /// - Parameter date: `nil` takes the wall clock; fixed, it is what lets two commits of the
    ///   same tree and date get the same id.
    /// - Throws: ``Git2Error`` when the tree id is unknown, the signature is refused, or the
    ///   write fails.
    public func commit(tree id: String, message: String, author: Git2Signature, at date: Date? = nil) throws -> String {
        var treeOid = git_oid()
        try check(git_oid_fromstr(&treeOid, id))
        var tree: OpaquePointer?
        try check(git_tree_lookup(&tree, pointer, &treeOid))
        defer { git_tree_free(tree) }

        var signature: UnsafeMutablePointer<git_signature>?
        if let date {
            try check(git_signature_new(&signature, author.name, author.email, git_time_t(date.timeIntervalSince1970), 0))
        } else {
            try check(git_signature_now(&signature, author.name, author.email))
        }
        defer { git_signature_free(signature) }

        var parent: OpaquePointer?
        if !isHeadUnborn {
            var reference: OpaquePointer?
            try check(git_repository_head(&reference, pointer))
            defer { git_reference_free(reference) }
            guard let target = git_reference_target(reference) else { throw Git2Error.missingResult }
            var headOid = target.pointee
            try check(git_commit_lookup(&parent, pointer, &headOid))
        }
        defer { if parent != nil { git_commit_free(parent) } }

        var commitOid = git_oid()
        if parent != nil {
            var parentBox: OpaquePointer? = parent
            _ = try withUnsafeMutablePointer(to: &parentBox) { parents in
                try check(
                    git_commit_create(&commitOid, pointer, "HEAD", signature, signature, nil, message, tree, 1, parents)
                )
            }
        } else {
            try check(git_commit_create(&commitOid, pointer, "HEAD", signature, signature, nil, message, tree, 0, nil))
        }
        return String(oid: commitOid)
    }
}

extension String {
    /// libgit2 writes into a caller-provided buffer of `GIT_OID_MAX_HEXSIZE + 1`; the string is
    /// built from the bytes it wrote rather than from the whole buffer.
    init(oid: git_oid) {
        var oid = oid
        var buffer = [UInt8](repeating: 0, count: Int(GIT_OID_MAX_HEXSIZE) + 1)
        buffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            git_oid_tostr(base.assumingMemoryBound(to: CChar.self), raw.count, &oid)
        }
        // SHA-1 fills 40 of the 64 the buffer allows for SHA-256, so the string ends where
        // libgit2's terminator is, not where the buffer does. The decode cannot fail — libgit2
        // writes hex — but it is asked failably so no byte is guessed at.
        self = String(bytes: buffer.prefix { $0 != 0 }, encoding: .utf8) ?? ""
    }
}
