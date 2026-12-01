import Foundation
import Models

/// Applying a reviewer's edit to a file in a working tree.
///
/// Deliberately free of git, and shared by both working-tree implementations for that reason: an
/// edit writes file *content* and leaves the index alone, which is why editing a viewed hunk clears
/// its checkbox without unstaging anything (ADR-009). There is nothing here for a port
/// from the shell-out to libgit2 to change — only the root the path is resolved against differs.
enum WorkingTreeEdit {
    /// Read as bytes, verify, splice, replace.
    ///
    /// `@concurrent` because every step blocks on the file system, and an edit must not do that on
    /// whatever executor sent it.
    ///
    /// - Parameters:
    ///   - edit: The region to replace and the bytes it must still hold.
    ///   - repository: The working tree's root, which `edit.path` is relative to.
    /// - Throws: `ReviewError.writeFailed` when the target is not a regular file inside the
    ///   repository or cannot be written; `ReviewError.editConflicted` when the bytes moved
    ///   under the edit.
    @concurrent
    static func apply(_ edit: FileEdit, in repository: URL) async throws {
        let manager = FileManager.default
        let target = try target(for: edit.path, in: repository, reason: ReviewError.writeFailed)

        let data: Data
        do {
            data = try Data(contentsOf: target)
        } catch {
            throw ReviewError.writeFailed(path: edit.path, reason: error.localizedDescription)
        }

        let edited = try edit.applying(to: data)

        do {
            let staging = try manager.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: target,
                create: true
            )
            defer { try? manager.removeItem(at: staging) }
            let incoming = staging.appending(path: target.lastPathComponent)
            try edited.write(to: incoming)
            // `replaceItemAt` keeps the original's permissions and metadata, where a
            // plain rewrite would reset them to the process defaults.
            _ = try manager.replaceItemAt(target, withItemAt: incoming)
        } catch {
            throw ReviewError.writeFailed(path: edit.path, reason: error.localizedDescription)
        }
    }

    /// The whole file, for the editing session that holds it rather than a hunk's slice
    /// (ADR-010).
    ///
    /// - Throws: `ReviewError.editRefused` when the target is not a regular file inside the
    ///   repository or cannot be read.
    @concurrent
    static func read(_ path: String, in repository: URL) async throws -> FileText {
        let target = try target(for: path, in: repository, reason: ReviewError.editRefused)
        let data: Data
        do {
            data = try Data(contentsOf: target)
        } catch {
            throw ReviewError.editRefused(path: path, reason: error.localizedDescription)
        }
        return FileText(data)
    }

    /// The three probes every entry point needs before it touches bytes: a tracked symlink, a
    /// non-regular file, and a path that resolves outside the repository — resolved once here so
    /// the write and the read report it in their own vocabulary (ADR-010).
    private static func target(
        for path: String,
        in repository: URL,
        reason: (String, String) -> ReviewError
    ) throws -> URL {
        let manager = FileManager.default
        let target = repository.appending(path: path)

        // `attributesOfItem` does not follow a trailing symlink — the one probe that tells
        // a tracked symlink, whose write would land at its destination, from a regular file.
        guard let attributes = try? manager.attributesOfItem(atPath: target.path(percentEncoded: false)) else {
            throw reason(path, "the file no longer exists")
        }
        guard attributes[.type] as? FileAttributeType == .typeRegular else {
            throw reason(path, "the target is not a regular file")
        }
        // The privacy constraint says writes stay inside the repository; resolving both
        // sides catches `..` segments and symlinked directories alike.
        let root = repository.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        let resolved = target.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        guard resolved.hasPrefix(root.hasSuffix("/") ? root : root + "/") else {
            throw reason(path, "the target resolves outside the repository")
        }
        return target
    }
}

extension FileText {
    /// Split on the newline byte alone, exactly as `FileEdit.lines(of:)` does: a CRLF line keeps
    /// its `\r` as content and survives the round trip untouched.
    fileprivate init(_ data: Data) {
        let newline: UInt8 = 0x0A
        guard !data.isEmpty else {
            self.init(lines: [], hasTrailingNewline: true)
            return
        }
        var lines: [String] = []
        var start = data.startIndex
        for index in data.indices where data[index] == newline {
            // swiftlint:disable:next optional_data_string_conversion
            lines.append(String(decoding: data[start..<index], as: UTF8.self))
            start = data.index(after: index)
        }
        let hasTrailingNewline = start == data.endIndex
        if !hasTrailingNewline {
            // swiftlint:disable:next optional_data_string_conversion
            lines.append(String(decoding: data[start...], as: UTF8.self))
        }
        self.init(lines: lines, hasTrailingNewline: hasTrailingNewline)
    }
}
