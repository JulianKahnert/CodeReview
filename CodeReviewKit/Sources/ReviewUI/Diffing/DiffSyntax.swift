import Models
import SourceLexing

/// A hunk's lines classified for colouring, resolved from the diff rather than from a file: the
/// old side and the new side are lexed as two separate streams and never interleaved, because a
/// removed and an added line belong to two token states of two file versions — one stream over
/// the hunk as it is rendered produces garbage inside any multiline construct.
enum DiffSyntax {
    /// Runs per line, in each line's own UTF-16 offsets. A line with nothing to colour is absent.
    static func runs(of hunk: DiffHunk, language: SourceLanguage) -> [DiffLine.ID: [TokenRun]] {
        guard language != .plain else { return [:] }
        var result: [DiffLine.ID: [TokenRun]] = [:]
        // Old first, so the new side's pass overwrites the context lines both streams carry: the
        // post-image is what is being judged, so a context line reads in the new side's state.
        for side in Side.allCases {
            let lines = hunk.lines.filter { side.carries($0.kind) }
            guard !lines.isEmpty else { continue }
            let stream = lines.map(\.text).joined(separator: "\n")
            slice(SourceLexer.runs(in: stream, language: language), over: lines, into: &result)
        }
        return result
    }

    /// The insert buffer is one hunk's new side already (ADR-010), so it is lexed whole —
    /// no slicing, and no cache, because a keystroke changes it and every lookup would miss.
    static func runs(inBuffer text: String, language: SourceLanguage) -> [TokenRun] {
        guard language != .plain else { return [] }
        return SourceLexer.runs(in: text, language: language)
    }

    /// Which lines a side's stream is made of. `.noNewline` is git's marker, not source, so it
    /// belongs to neither and keeps no runs at all.
    private enum Side: CaseIterable {
        case old
        case new

        func carries(_ kind: DiffLine.Kind) -> Bool {
            switch kind {
            case .context: true
            case .removal: self == .old
            case .addition: self == .new
            case .noNewline: false
            }
        }
    }

    /// Cuts one stream's runs back onto the lines it was joined from, rebasing each to the line's
    /// own offsets. A run that spans the joining newline — a block comment, a multiline string —
    /// is clipped and carried into the next line rather than dropped.
    private static func slice(
        _ runs: [TokenRun],
        over lines: [DiffLine],
        into result: inout [DiffLine.ID: [TokenRun]]
    ) {
        var lineStart = 0
        var cursor = runs.startIndex
        for line in lines {
            let lineEnd = lineStart + line.text.utf16.count
            var own: [TokenRun] = []
            while cursor < runs.endIndex {
                let run = runs[cursor]
                guard run.range.lowerBound < lineEnd else { break }
                let lower = max(run.range.lowerBound, lineStart)
                let upper = min(run.range.upperBound, lineEnd)
                if lower < upper {
                    own.append(TokenRun(kind: run.kind, range: (lower - lineStart)..<(upper - lineStart)))
                }
                guard run.range.upperBound <= lineEnd else { break }
                cursor += 1
            }
            // Assigned even when empty: the new side's pass has to be able to *clear* a context
            // line the old side painted, or a construct that only the removed lines opened keeps
            // colouring a post-image it is no longer part of.
            result[line.id] = own.isEmpty ? nil : own
            lineStart = lineEnd + 1
        }
    }
}
