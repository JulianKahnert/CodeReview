import Models

/// `git diff --unified=<n>`, done from the outside: a host that answers with a fixed three lines of
/// context still has to render at whatever context the review asks for, and the only
/// material for that is the file itself.
///
/// Pure text in, hunks out — no transport, no cache — because this is the highest-risk arithmetic in
/// pull-request mode: a mistake here shows the reviewer lines that are not in the file, or numbers
/// them wrong, and neither is something a rendered screenshot would catch.
///
/// The rule it implements is git's own. Each hunk is reduced to the lines it actually *changes*,
/// which is what lets the context both grow past and shrink below the three lines the host chose;
/// the context is then re-cut around that core, and two hunks whose contexts meet become one hunk —
/// exactly the shape `git diff -U<n>` produces.
enum HunkWidener {
    /// Which side of the diff the blob numbers. A file's head content is the new side; a deleted
    /// file has no head content, so its base content — numbering the old side — is what widens it.
    enum Side: Equatable, Sendable {
        case new
        case old
    }

    /// The widened hunks, or `hunks` unchanged when the blob cannot be lined up with them — a head
    /// that moved between the two calls, which must degrade to the host's own patch rather than
    /// splice lines from one version of a file into another version's diff.
    static func widened(
        _ hunks: [DiffHunk],
        in blob: BlobText,
        context: Int,
        indexing side: Side = .new
    ) -> [DiffHunk] {
        guard !hunks.isEmpty, context >= 0, aligns(hunks, with: blob, on: side) else { return hunks }

        let cores = hunks.map(core(of:))
        // Clamped to the file, so `.full`'s sentinel cannot overflow the arithmetic below.
        let reach = min(context, blob.lines.count)
        let spans = cores.map { core in
            let span = side == .new ? core.new : core.old
            return max(0, span.lowerBound - reach) ..< min(blob.lines.count, span.upperBound + reach)
        }

        var widened: [DiffHunk] = []
        for group in groups(of: spans) {
            widened.append(
                hunk(
                    id: widened.count,
                    group: group,
                    hunks: hunks,
                    cores: cores,
                    spans: spans,
                    blob: blob,
                    side: side
                )
            )
        }
        return widened
    }

    // MARK: - Grouping

    /// Hunks whose widened contexts meet or overlap, as index runs. Touching counts: two changes
    /// with no unchanged line left between them are one hunk to git, and rendering them as two
    /// would claim a gap that is not there.
    private static func groups(of spans: [Range<Int>]) -> [[Int]] {
        var groups: [[Int]] = []
        for index in spans.indices {
            if let previous = groups.last?.last, spans[index].lowerBound <= spans[previous].upperBound {
                groups[groups.count - 1].append(index)
            } else {
                groups.append([index])
            }
        }
        return groups
    }

    // MARK: - One hunk's core

    /// A hunk stripped down to the lines it changes: where they sit on each side, and the slice of
    /// the hunk's own lines that carries them.
    private struct Core {
        var lines: ArraySlice<DiffLine>
        /// 0-based, half-open. Empty where a side has no line of its own — a pure insertion names a
        /// position on the old side, and a pure deletion one on the new side.
        var old: Range<Int>
        var new: Range<Int>
    }

    private static func core(of hunk: DiffHunk) -> Core {
        var old = IndexSplice.baseRegion(of: hunk).lowerBound
        var new = IndexSplice.worktreeRegion(of: hunk).lowerBound
        var oldBounds: (lower: Int, upper: Int)?
        var newBounds: (lower: Int, upper: Int)?
        var first: Int?
        var last: Int?

        for (offset, line) in hunk.lines.enumerated() {
            switch line.kind {
            case .addition, .removal:
                if first == nil { first = offset }
                last = offset
                oldBounds = (
                    min(oldBounds?.lower ?? old, old),
                    max(oldBounds?.upper ?? old, line.oldNumber == nil ? old : old + 1)
                )
                newBounds = (
                    min(newBounds?.lower ?? new, new),
                    max(newBounds?.upper ?? new, line.newNumber == nil ? new : new + 1)
                )

            case .noNewline:
                // The marker belongs to the line it follows: kept with the core when a change is
                // what it followed, so "this side has no final newline" survives the re-cut.
                if last != nil, last == offset - 1 { last = offset }

            case .context:
                break
            }
            if line.oldNumber != nil { old += 1 }
            if line.newNumber != nil { new += 1 }
        }

        guard let first, let last, let oldBounds, let newBounds else {
            // No change at all — an exact rename's empty patch, or a hunk of pure context. Nothing
            // to re-cut around, so the hunk is its own core.
            return Core(
                lines: hunk.lines[...],
                old: IndexSplice.baseRegion(of: hunk),
                new: IndexSplice.worktreeRegion(of: hunk)
            )
        }
        return Core(
            lines: hunk.lines[first...last],
            old: oldBounds.lower..<oldBounds.upper,
            new: newBounds.lower..<newBounds.upper
        )
    }

    // MARK: - Rebuilding

    private static func hunk(
        id: Int,
        group: [Int],
        hunks: [DiffHunk],
        cores: [Core],
        spans: [Range<Int>],
        blob: BlobText,
        side: Side
    ) -> DiffHunk {
        func span(of index: Int) -> Range<Int> {
            side == .new ? cores[index].new : cores[index].old
        }

        let first = group[0]
        let last = group[group.count - 1]
        let leading = spans[first].lowerBound..<span(of: first).lowerBound
        let trailing = span(of: last).upperBound..<spans[last].upperBound

        var rebuilt: [(kind: DiffLine.Kind, text: String)] = []
        for line in blob.lines[leading] {
            rebuilt.append((.context, line))
        }
        for (offset, index) in group.enumerated() {
            for line in cores[index].lines {
                rebuilt.append((line.kind, line.text))
            }
            guard offset + 1 < group.count else { continue }
            // Between two merged cores lies nothing but unchanged lines, on both sides alike, so
            // the blob is where they come from just as the outer context does.
            let gap = span(of: index).upperBound..<max(span(of: index).upperBound, span(of: group[offset + 1]).lowerBound)
            for line in blob.lines[gap] {
                rebuilt.append((.context, line))
            }
        }
        for line in blob.lines[trailing] {
            rebuilt.append((.context, line))
        }
        // git writes the marker whenever the *rendered* content reaches an unterminated end of
        // file. The host's patch already carries it where the change itself reached that far, which
        // is what the last check keeps this from doubling.
        if !blob.hasTrailingNewline, !blob.lines.isEmpty,
           spans[last].upperBound == blob.lines.count, rebuilt.last?.kind != .noNewline {
            rebuilt.append((.noNewline, " No newline at end of file"))
        }

        let above = leading.count
        var oldNumber = cores[first].old.lowerBound - above + 1
        var newNumber = cores[first].new.lowerBound - above + 1
        let oldStart = oldNumber
        let newStart = newNumber
        var lines: [DiffLine] = []
        lines.reserveCapacity(rebuilt.count)
        for entry in rebuilt {
            switch entry.kind {
            case .context:
                lines.append(
                    DiffLine(id: lines.count, kind: .context, oldNumber: oldNumber, newNumber: newNumber, text: entry.text)
                )
                oldNumber += 1
                newNumber += 1

            case .addition:
                lines.append(
                    DiffLine(id: lines.count, kind: .addition, oldNumber: nil, newNumber: newNumber, text: entry.text)
                )
                newNumber += 1

            case .removal:
                lines.append(
                    DiffLine(id: lines.count, kind: .removal, oldNumber: oldNumber, newNumber: nil, text: entry.text)
                )
                oldNumber += 1

            case .noNewline:
                lines.append(
                    DiffLine(id: lines.count, kind: .noNewline, oldNumber: nil, newNumber: nil, text: entry.text)
                )
            }
        }

        let oldCount = lines.count(where: { $0.oldNumber != nil })
        let newCount = lines.count(where: { $0.newNumber != nil })
        return DiffHunk(
            id: id,
            // git reports an empty side by the line it sits after rather than by a first line, which
            // is the inverse of `IndexSplice.region(start:count:)`.
            oldStart: oldCount == 0 ? oldStart - 1 : oldStart,
            oldCount: oldCount,
            newStart: newCount == 0 ? newStart - 1 : newStart,
            newCount: newCount,
            heading: hunks[first].heading,
            lines: lines
        )
    }

    // MARK: - The one precondition

    /// Whether every line the hunks claim about the indexed side is the line the blob has there.
    /// The patch and the blob are two separate answers from the host, and a force-push between them
    /// would otherwise splice one version's lines into the other's diff.
    private static func aligns(_ hunks: [DiffHunk], with blob: BlobText, on side: Side) -> Bool {
        for hunk in hunks {
            for line in hunk.lines {
                guard let number = side == .new ? line.newNumber : line.oldNumber else { continue }
                guard blob.lines.indices.contains(number - 1), blob.lines[number - 1] == line.text else {
                    return false
                }
            }
        }
        return true
    }
}
