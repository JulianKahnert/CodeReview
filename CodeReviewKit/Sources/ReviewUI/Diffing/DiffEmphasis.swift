import Models

/// Which stretches of a hunk's changed lines differ from the line they replace, resolved from the
/// diff rather than from a file: the pairing is the hunk's own change runs (ADR-009) cut into
/// removal-then-addition blocks, never a second private notion of what belongs together.
enum DiffEmphasis {
    /// Ranges per line, in each line's own UTF-16 offsets. A line with nothing to emphasise is
    /// absent — a context line, a removal or addition the block has no counterpart for, and a pair
    /// that reads as a rewrite, all of which the line's own tint already describes.
    static func ranges(of hunk: DiffHunk) -> [DiffLine.ID: [Range<Int>]] {
        var result: [DiffLine.ID: [Range<Int>]] = [:]
        for run in hunk.changeRuns {
            var removals: [DiffLine] = []
            var additions: [DiffLine] = []

            func closeBlock() {
                for (removal, addition) in pairs(of: removals, with: additions) {
                    let ranges = IntralineDiff.ranges(removed: removal.text, added: addition.text)
                    result[removal.id] = ranges.removed.isEmpty ? nil : ranges.removed
                    result[addition.id] = ranges.added.isEmpty ? nil : ranges.added
                }
                removals = []
                additions = []
            }

            for line in hunk.lines[run.lineIndices] {
                switch line.kind {
                case .removal:
                    // A removal after an addition opens a second block: at `-U0` two change groups
                    // abut with no context line between them to close the first.
                    if !additions.isEmpty { closeBlock() }
                    removals.append(line)

                case .addition:
                    additions.append(line)

                // git's no-newline marker qualifies the line above it; it is not a side of anything.
                case .noNewline, .context:
                    break
                }
            }
            closeBlock()
        }
        return result
    }

    /// Who is compared with whom. Lines equal but for their lead anchor the block against
    /// itself — a wrapper's arrival shifts every position by one, and positional pairing then
    /// marks lines that merely share a word. Between anchors, and wherever nothing anchors,
    /// position pairs as before and the surplus side keeps no counterpart.
    private static func pairs(
        of removals: [DiffLine],
        with additions: [DiffLine]
    ) -> [(removal: DiffLine, addition: DiffLine)] {
        var pairs: [(DiffLine, DiffLine)] = []
        var removalStart = 0
        var additionStart = 0
        for anchor in anchors(of: removals, and: additions) + [(removals.count, additions.count)] {
            for offset in 0..<min(anchor.0 - removalStart, anchor.1 - additionStart) {
                pairs.append((removals[removalStart + offset], additions[additionStart + offset]))
            }
            if anchor.0 < removals.count {
                pairs.append((removals[anchor.0], additions[anchor.1]))
            }
            removalStart = anchor.0 + 1
            additionStart = anchor.1 + 1
        }
        return pairs
    }

    /// Index pairs of lines equal but for their leading whitespace, in order — the longest such
    /// subsequence, weighted by printed length so a brace or a blank line cannot outvote code.
    private static func anchors(of removals: [DiffLine], and additions: [DiffLine]) -> [(Int, Int)] {
        // Past the cap the block pairs by position alone; the table never exceeds this squared.
        guard removals.count <= maxBlockLines, additions.count <= maxBlockLines else { return [] }
        let oldKeys = removals.map { $0.text.drop(while: \.isWhitespace) }
        let newKeys = additions.map { $0.text.drop(while: \.isWhitespace) }

        let rows = oldKeys.count
        let columns = newKeys.count
        guard rows > 0, columns > 0 else { return [] }
        var scores = [Int](repeating: 0, count: (rows + 1) * (columns + 1))
        for row in stride(from: rows - 1, through: 0, by: -1) {
            for column in stride(from: columns - 1, through: 0, by: -1) {
                let here = row * (columns + 1) + column
                scores[here] = oldKeys[row] == newKeys[column]
                    ? scores[here + columns + 2] + max(1, oldKeys[row].utf16.count)
                    : max(scores[here + columns + 1], scores[here + 1])
            }
        }
        var anchors: [(Int, Int)] = []
        var row = 0
        var column = 0
        while row < rows, column < columns {
            let here = row * (columns + 1) + column
            // Taken only on the optimal path: a blank line matches every blank line, and taking
            // one greedily could displace the code anchor that outweighs it.
            if oldKeys[row] == newKeys[column],
               scores[here] == scores[here + columns + 2] + max(1, oldKeys[row].utf16.count) {
                anchors.append((row, column))
                row += 1
                column += 1
            } else if scores[here + columns + 1] >= scores[here + 1] {
                row += 1
            } else {
                column += 1
            }
        }
        return anchors
    }

    private static let maxBlockLines = 512
}
