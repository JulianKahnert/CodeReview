/// Pure text in, values out — no process launching, no file system — so the awkward
/// shapes (renames, binary files, missing trailing newlines, one-line hunks) are
/// covered by ordinary unit tests instead of by building a repository first.
package enum UnifiedDiff {
    /// One `diff --git` section of a patch.
    package struct FilePatch: Equatable {
        /// Path on the old side, `nil` when the section reads `--- /dev/null`, and
        /// also `nil` for sections that carry no `---` line at all (binary files,
        /// pure mode changes, exact renames).
        var oldPath: String?
        var newPath: String?
        var diff: FileDiff
    }

    /// Split and matched over the UTF-8 view, not over `Character`s: `"\r\n"` is a
    /// single `Character` in Swift, so a Character-based split never finds the `"\n"`
    /// inside CRLF content and the whole hunk fuses into one line — and grapheme
    /// breaking over an entire patch is also the most expensive way to find newlines.
    package static func parse(_ patch: String) -> [FilePatch] {
        var patches: [FilePatch] = []
        var section: SectionBuilder?

        func flush() {
            if let section {
                patches.append(section.build())
            }
        }

        // The final newline terminates the last line rather than starting a new one.
        // Kept as a line it would read as an empty context line at the end of the last
        // hunk, silently adding content the file does not have; taking lines only out
        // of a non-empty remainder drops exactly that one, while an interior empty
        // line still comes through.
        var remainder = patch[...]
        while !remainder.isEmpty {
            let line: Substring
            if let lineBreak = remainder.utf8.firstIndex(of: Marker.newline) {
                line = remainder[..<lineBreak]
                remainder = remainder[remainder.utf8.index(after: lineBreak)...]
            } else {
                line = remainder
                remainder = remainder[remainder.endIndex...]
            }

            if line.utf8.starts(with: Marker.section) {
                flush()
                section = SectionBuilder()
            } else {
                section?.consume(line)
            }
        }
        flush()
        return patches
    }

    /// The framing markers as bytes, hoisted so the per-line loop compares raw UTF-8
    /// instead of building a prefix string per line.
    private enum Marker {
        static let newline = UInt8(ascii: "\n")
        static let section = Array("diff --git ".utf8)
        static let oldPath = Array("--- ".utf8)
        static let newPath = Array("+++ ".utf8)
        static let binaryFiles = Array("Binary files ".utf8)
        static let binaryPatch = Array("GIT binary patch".utf8)
        static let hunk = Array("@@ -".utf8)
    }

    /// Folds one `diff --git` section as its lines stream by, so `parse` never buffers
    /// a section's lines into an array it would only walk a second time.
    private struct SectionBuilder {
        private var oldPath: String?
        private var newPath: String?
        private var isBinary = false
        private var hunks: [DiffHunk] = []
        private var current: HunkBuilder?

        mutating func consume(_ line: Substring) {
            // `---`/`+++`/`Binary files` only mean anything before the first `@@`;
            // afterwards they are file content that happens to start that way.
            if current == nil {
                if line.utf8.starts(with: Marker.oldPath) {
                    oldPath = UnifiedDiff.path(fromHeaderLine: line, droppingPrefixOfLength: 4)
                    return
                }
                if line.utf8.starts(with: Marker.newPath) {
                    newPath = UnifiedDiff.path(fromHeaderLine: line, droppingPrefixOfLength: 4)
                    return
                }
                if line.utf8.starts(with: Marker.binaryFiles) || line.utf8.starts(with: Marker.binaryPatch) {
                    isBinary = true
                    return
                }
            }

            if let header = UnifiedDiff.hunkHeader(line) {
                if let current {
                    hunks.append(current.build())
                }
                current = HunkBuilder(id: hunks.count, header: header)
                return
            }

            guard current != nil else { return }
            if current?.append(line) != true {
                // Anything that is not a diff line closes the hunk — in practice only
                // git's trailing metadata, since `parse` splits sections beforehand.
                if let current {
                    hunks.append(current.build())
                }
                current = nil
            }
        }

        func build() -> FilePatch {
            var allHunks = hunks
            if let current {
                allHunks.append(current.build())
            }
            return FilePatch(
                oldPath: oldPath,
                newPath: newPath,
                diff: isBinary ? .binary : .text(allHunks)
            )
        }
    }

    /// Strips git's `a/`/`b/` prefix. `/dev/null` means the file does not exist on
    /// that side. Quoted paths are handed back verbatim.
    private static func path(fromHeaderLine line: Substring, droppingPrefixOfLength length: Int) -> String? {
        var value = line.dropFirst(length)
        // git terminates these two header lines with a TAB whenever the path contains
        // whitespace — its disambiguation for `patch`. A path that really contains a
        // tab is C-quoted instead, so an unquoted tab is always the terminator.
        if !value.hasPrefix("\""), let tab = value.firstIndex(of: "\t") {
            value = value[value.startIndex..<tab]
        }
        guard value != "/dev/null" else { return nil }
        guard value.hasPrefix("a/") || value.hasPrefix("b/") else { return String(value) }
        return String(value.dropFirst(2))
    }

    /// Usually there is exactly one section, but a type change — a file replaced by a
    /// symlink, or converted into a submodule — comes back as a `deleted file` followed
    /// by a `new file` section for the same path. Concatenating their hunks reads as
    /// what it is: the old content removed, the new content added.
    package static func combine(_ sections: [FilePatch]) -> FileDiff {
        if sections.contains(where: { $0.diff == .binary }) {
            return .binary
        }
        var hunks: [DiffHunk] = []
        for section in sections {
            guard case let .text(sectionHunks) = section.diff else { continue }
            for hunk in sectionHunks {
                // Renumbered so ids stay unique across the merged file — the diff pane
                // builds its row identity from them.
                hunks.append(
                    DiffHunk(
                        id: hunks.count,
                        oldStart: hunk.oldStart,
                        oldCount: hunk.oldCount,
                        newStart: hunk.newStart,
                        newCount: hunk.newCount,
                        heading: hunk.heading,
                        lines: hunk.lines
                    )
                )
            }
        }
        return .text(hunks)
    }

    /// Reads `@@ -12,5 +12,6 @@ optional heading`.
    ///
    /// Hand-parsed rather than matched with a `Regex`: this runs once per line of a
    /// diff that can be thousands of lines long, and `Regex` is not `Sendable`, so a
    /// shared compiled pattern would need an unchecked global.
    private static func hunkHeader(_ line: Substring) -> HunkHeader? {
        guard line.utf8.starts(with: Marker.hunk) else { return nil }
        let body = line.dropFirst(4)
        // The ranges are digits and commas only, so the first ` @@` always closes them.
        guard let close = body.firstRange(of: " @@") else { return nil }
        let ranges = body[body.startIndex..<close.lowerBound]
        guard let separator = ranges.firstRange(of: " +") else { return nil }

        guard let old = span(ranges[ranges.startIndex..<separator.lowerBound]),
              let new = span(ranges[separator.upperBound...])
        else { return nil }

        var heading = body[close.upperBound...]
        if heading.hasPrefix(" ") {
            heading = heading.dropFirst()
        }
        return HunkHeader(
            oldStart: old.start,
            oldCount: old.count,
            newStart: new.start,
            newCount: new.count,
            heading: String(heading)
        )
    }

    /// Reads `12,5`, or `12` — an omitted count means one line, as in `@@ -3 +3,2 @@`.
    private static func span(_ text: Substring) -> (start: Int, count: Int)? {
        let parts = text.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        guard let start = parts.first.flatMap({ Int($0) }) else { return nil }
        guard parts.count == 2 else { return (start, 1) }
        guard let count = Int(parts[1]) else { return nil }
        return (start, count)
    }

    private struct HunkHeader {
        let oldStart: Int
        let oldCount: Int
        let newStart: Int
        let newCount: Int
        let heading: String
    }

    private struct HunkBuilder {
        let id: Int
        let header: HunkHeader
        private var lines: [DiffLine] = []
        private var oldNumber: Int
        private var newNumber: Int

        init(id: Int, header: HunkHeader) {
            self.id = id
            self.header = header
            self.oldNumber = header.oldStart
            self.newNumber = header.newStart
            // Capped because the header counts are unvalidated input — a forged
            // `@@ -1,2000000000 +1,1 @@` must not reserve gigabytes up front.
            lines.reserveCapacity(min(max(header.oldCount, header.newCount), 4_096))
        }

        /// Returns `false` when `line` does not belong to this hunk. The marker is the
        /// line's first byte, not its first `Character`: a combining mark straight
        /// after the marker would otherwise fuse with it into one grapheme and
        /// disguise the line's kind.
        mutating func append(_ line: Substring) -> Bool {
            let kind: DiffLine.Kind
            switch line.utf8.first {
            case UInt8(ascii: "+"): kind = .addition
            case UInt8(ascii: "-"): kind = .removal
            case UInt8(ascii: " "): kind = .context
            case UInt8(ascii: "\\"): kind = .noNewline

            // A context line that is empty loses its marker space to editors and
            // pipelines that strip trailing whitespace; treat it as context.
            case nil: kind = .context

            default: return false
            }

            let text = line.isEmpty ? "" : String(line[line.utf8.index(after: line.utf8.startIndex)...])
            switch kind {
            case .context:
                lines.append(DiffLine(id: lines.count, kind: kind, oldNumber: oldNumber, newNumber: newNumber, text: text))
                oldNumber += 1
                newNumber += 1

            case .addition:
                lines.append(DiffLine(id: lines.count, kind: kind, oldNumber: nil, newNumber: newNumber, text: text))
                newNumber += 1

            case .removal:
                lines.append(DiffLine(id: lines.count, kind: kind, oldNumber: oldNumber, newNumber: nil, text: text))
                oldNumber += 1

            case .noNewline:
                lines.append(DiffLine(id: lines.count, kind: kind, oldNumber: nil, newNumber: nil, text: text))
            }
            return true
        }

        func build() -> DiffHunk {
            DiffHunk(
                id: id,
                oldStart: header.oldStart,
                oldCount: header.oldCount,
                newStart: header.newStart,
                newCount: header.newCount,
                heading: header.heading,
                lines: lines
            )
        }
    }
}
