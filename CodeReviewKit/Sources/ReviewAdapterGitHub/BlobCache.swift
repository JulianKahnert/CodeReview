import Models

/// A file's content as everything below the seam needs it: its lines, and whether the last one is
/// terminated.
///
/// Split on the newline byte alone, so a CRLF file keeps its `\r` as content — the same discipline
/// `FileEdit` splices with, which is what lets a widened context line round-trip byte for byte.
/// Over the UTF-8 view rather than over `Character`s because `"\r\n"` is a single `Character` in
/// Swift, and a grapheme-based split never finds the newline inside it (see `UnifiedDiff.parse`).
struct BlobText: Equatable, Sendable {
    var lines: [String]
    /// A file that does not end in a newline is what git's `\ No newline at end of file` marker
    /// reports, so a widened hunk that reaches the end has to know.
    var hasTrailingNewline: Bool

    init(lines: [String], hasTrailingNewline: Bool) {
        self.lines = lines
        self.hasTrailingNewline = hasTrailingNewline
    }

    init(_ text: String) {
        var lines: [String] = []
        var remainder = text[...]
        while !remainder.isEmpty {
            if let lineBreak = remainder.utf8.firstIndex(of: UInt8(ascii: "\n")) {
                lines.append(String(remainder[..<lineBreak]))
                remainder = remainder[remainder.utf8.index(after: lineBreak)...]
            } else {
                lines.append(String(remainder))
                remainder = remainder[remainder.endIndex...]
            }
        }
        self.lines = lines
        hasTrailingNewline = text.utf8.last == UInt8(ascii: "\n")
    }
}

/// Blob text kept for the length of a session, keyed by the path *and* the object it was read at.
///
/// Content-addressed, which is the whole reason a cache is safe here: a pull request whose head
/// moved names different blobs, so an entry can never be stale — it can only become unused. Widening
/// the same review from three lines to four would otherwise re-download every changed file, and
/// `write(_:.text(_:))`'s precondition would download one more time again.
actor BlobCache {
    static let shared = BlobCache()

    /// No capacity of ours: it was raised once already, because at 128 entries a 619-file review
    /// evicted its first file long before the last arrived and every re-read — a poll, an app
    /// activation, a context step — paid the whole download again. A number big enough for the
    /// largest review is a number that no longer bounds anything, which is the admission that
    /// picking one was the wrong move; `NSCache` evicts on memory pressure instead.
    private struct Key: Hashable, Sendable {
        let path: String
        let object: String
    }

    private let entries = MemoCache<Key, BlobText>()

    func text(
        of path: String,
        at object: String,
        fetching fetch: @Sendable () async throws -> BlobText
    ) async throws -> BlobText {
        let key = Key(path: path, object: object)
        if let cached = entries[key] { return cached }

        let text = try await fetch()
        // Two reads of the same file can be in flight at once; the fetch is content-addressed, so
        // the second simply stores an equal value.
        entries[key] = text
        return text
    }

    /// Only the tests need this; a session's cache is only ever added to.
    func removeAll() {
        entries.removeAll()
    }
}
