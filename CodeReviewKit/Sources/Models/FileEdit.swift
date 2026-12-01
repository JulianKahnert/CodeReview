import Foundation

/// One replacement of a file's new-side line range, carrying its own precondition. Verified
/// as bytes, because the diff's text is a lenient *display* decode that does not always
/// round-trip to what is on disk (ADR-010).
public struct FileEdit: Equatable, Sendable {
    /// Repository-relative — the same identity the rest of the review keys on.
    public let path: String
    /// 1-based new-side lines being replaced, half-open; empty for a pure insertion.
    public let lines: Range<Int>
    public let replacement: [String]
    /// The precondition. A mismatch on disk means the edit is stale, not that the
    /// splice should guess.
    public let expecting: [String]
    /// Whether the content ends in a newline where the edit reaches EOF — the naive
    /// splice would silently add or drop it.
    public let hasTrailingNewline: Bool

    public init(
        path: String,
        lines: Range<Int>,
        replacement: [String],
        expecting: [String],
        hasTrailingNewline: Bool
    ) {
        self.path = path
        self.lines = lines
        self.replacement = replacement
        self.expecting = expecting
        self.hasTrailingNewline = hasTrailingNewline
    }
}

extension FileEdit {
    /// The neutral material `write` is handed, turned into the vocabulary a local write applies.
    public init(_ contribution: TextContribution) {
        self.init(
            path: contribution.path,
            lines: contribution.lines,
            replacement: contribution.replacement,
            expecting: contribution.expecting,
            hasTrailingNewline: contribution.hasTrailingNewline
        )
    }

    /// What undoes this edit: `expecting` and `replacement` swapped, and the range shifted to
    /// where the replacement actually landed — one level of undo, no redo (ADR-010).
    public var inverse: FileEdit {
        FileEdit(
            path: path,
            lines: lines.lowerBound ..< lines.lowerBound + replacement.count,
            replacement: expecting,
            expecting: replacement,
            hasTrailingNewline: hasTrailingNewline
        )
    }
}

extension FileEdit {
    private static let newline: UInt8 = 0x0A

    /// Pure over bytes, so its edge cases are unit tests rather than process tests.
    public func applying(to data: Data) throws -> Data {
        let endsWithNewline = data.last == Self.newline
        var fileLines = Self.lines(of: data)
        if endsWithNewline {
            fileLines.removeLast()
        }

        let start = lines.lowerBound - 1
        let end = lines.upperBound - 1
        guard start >= 0, start <= end, end <= fileLines.count else {
            throw ReviewError.editConflicted(path: path)
        }

        let region = fileLines[start..<end]
        let regionReachesEOF = end == fileLines.count
        // At EOF the final newline is content and part of the precondition; elsewhere it is
        // structure the split accounted for. An empty region has no terminator to check.
        let newlineStateMatches = !regionReachesEOF || region.isEmpty || endsWithNewline == hasTrailingNewline
        guard region.elementsEqual(expecting.map { Data($0.utf8) }), newlineStateMatches else {
            // Bytes differ but their lenient decode is the expected text: nothing was edited,
            // the file just cannot be reproduced from its display value.
            // swiftlint:disable:next optional_data_string_conversion
            let textual = region.map { String(decoding: $0, as: UTF8.self) } == expecting
            throw textual && newlineStateMatches
                ? ReviewError.editUnrepresentable(path: path)
                : ReviewError.editConflicted(path: path)
        }

        var result = Array(fileLines[..<start])
        result.append(contentsOf: replacement.map { Data($0.utf8) })
        result.append(contentsOf: fileLines[end...])

        let resultEndsWithNewline: Bool = if !regionReachesEOF {
            endsWithNewline
        } else if !replacement.isEmpty {
            hasTrailingNewline
        } else if region.isEmpty {
            endsWithNewline
        } else {
            // The tail was deleted; the surviving last line was newline-terminated.
            true
        }

        var edited = Data(result.joined(separator: [Self.newline]))
        if resultEndsWithNewline, !result.isEmpty {
            edited.append(Self.newline)
        }
        return edited
    }

    /// Split on the newline byte only: a CRLF line keeps its `\r` as content and
    /// survives the round trip untouched.
    private static func lines(of data: Data) -> [Data] {
        guard !data.isEmpty else { return [] }

        var lines: [Data] = []
        var start = data.startIndex
        for index in data.indices where data[index] == newline {
            lines.append(Data(data[start..<index]))
            start = data.index(after: index)
        }
        lines.append(Data(data[start...]))
        return lines
    }
}
