import Foundation

/// Turning "mark this hunk" into a new index blob, with no git in it: the alignment
/// arithmetic and the byte handling are the two things a mark can get wrong, and both are
/// testable without a repository.
///
/// `git apply --cached` cannot do this job. A patch holding a *subset* of a file's hunks
/// shifts every new-side offset after the ones it leaves out, and `--unidiff-zero` takes away
/// the context that would let apply re-anchor them.
package enum IndexSplice {
    /// A file as its lines plus whether the last one is terminated. A missing final newline is
    /// content the reviewer can see (`DiffLine.Kind.noNewline`), so a splice has to carry it.
    package struct Lines: Equatable, Sendable {
        package var lines: [Data]
        package var isNewlineTerminated: Bool

        package static let empty = Lines(lines: [], isNewlineTerminated: true)

        package init(lines: [Data], isNewlineTerminated: Bool) {
            self.lines = lines
            self.isNewlineTerminated = isNewlineTerminated
        }
    }

    private static let newline = UInt8(ascii: "\n")

    /// Bytes rather than `String`: a file this app cannot decode must still round-trip through
    /// the index unchanged. Split on `\n` alone, and never on the terminator itself — the final
    /// newline ends the last line instead of starting an empty one.
    package static func lines(of content: Data) -> Lines {
        guard !content.isEmpty else { return .empty }
        var lines = content.split(separator: newline, omittingEmptySubsequences: false).map { Data($0) }
        let isNewlineTerminated = content.last == newline
        if isNewlineTerminated {
            lines.removeLast()
        }
        return Lines(lines: lines, isNewlineTerminated: isNewlineTerminated)
    }

    package static func content(of lines: Lines) -> Data {
        guard !lines.lines.isEmpty else { return Data() }
        var content = Data()
        for (offset, line) in lines.lines.enumerated() {
            if offset > 0 {
                content.append(newline)
            }
            content.append(line)
        }
        if lines.isNewlineTerminated {
            content.append(newline)
        }
        return content
    }

    // MARK: - Where a hunk sits

    /// git reports an empty range by the line it sits *after*, so a hunk that only removes
    /// lines names a position rather than a first line: `@@ -5,3 +4,0 @@` is the gap following
    /// new-side line 4. Every range below is 0-based and half-open.
    static func region(start: Int, count: Int) -> Range<Int> {
        let first = count == 0 ? start : start - 1
        return first ..< (first + count)
    }

    /// The hunk's worktree-side lines — for a display hunk (`HEAD` → worktree) and for an
    /// unstaged one (index → worktree) alike.
    package static func worktreeRegion(of hunk: DiffHunk) -> Range<Int> {
        region(start: hunk.newStart, count: hunk.newCount)
    }

    /// The other side: `HEAD`'s lines for a display hunk, the index's for an unstaged one.
    package static func baseRegion(of hunk: DiffHunk) -> Range<Int> {
        region(start: hunk.oldStart, count: hunk.oldCount)
    }

    /// A run's own slice of the worktree side — the hunk convention over the numbers
    /// `DiffHunk.changeRuns` reads off the lines (ADR-009).
    package static func worktreeRegion(of run: DiffHunk.ChangeRun) -> Range<Int> {
        region(start: run.newStart, count: run.newCount)
    }

    package static func baseRegion(of run: DiffHunk.ChangeRun) -> Range<Int> {
        region(start: run.oldStart, count: run.oldCount)
    }

    /// One hunk's answer to both questions the alignment fragments touching it decide: which
    /// of its own lines the index already holds, and which of those fragments' own removal
    /// lines nothing in the hunk claims — content this hunk's own mark cannot flush because it
    /// never claimed it in the first place (ADR-009, ADR-009).
    struct Explanation {
        /// Mirrors `viewedLineIDs`'s own answer.
        let viewedLines: Set<Int>
        /// A fragment removal line nothing here accounts for, each paired with the fragment it
        /// came from — the position a pseudo-hunk anchors on. Three shapes end up here: a gap
        /// fragment's removals whole (never entered the matching at all), a run-touching one no
        /// hunk removal's text matched, and — of those — only the ones whose own addition does
        /// *not* land where the hunk's own addition already sits (that shape is a stale re-stage
        /// of an edit already in flight, not content with nowhere else to appear).
        let unexplained: [(fragment: DiffHunk, line: DiffLine)]
    }

    /// Which of the hunk's change lines the index already holds (ADR-009), and which of the
    /// touching fragments' removals explain nothing here (ADR-009) — the one pass both answers
    /// come from, so they cannot disagree about what "explains" means.
    ///
    /// An addition is staged when no unstaged fragment re-adds its worktree line — positional,
    /// both diffs share the worktree side. A removal has no worktree line of its own, so it is
    /// matched by content, in order: the index keeps relative order, so the first pending
    /// fragment removal with the same text is its counterpart, and two identical lines can at
    /// worst swap verdicts with each other — the same bytes either way.
    static func explain(_ hunk: DiffHunk, alignedBy unstaged: [DiffHunk]) -> Explanation {
        let region = worktreeRegion(of: hunk)
        let relevant = unstaged
            .filter { regions(region, touches: worktreeRegion(of: $0)) }
            .sorted { $0.newStart < $1.newStart }
        let unstagedAdditions = Set(relevant.flatMap { fragment in
            fragment.lines.lazy.filter { $0.kind == .addition }.compactMap(\.newNumber)
        })
        // Removals match by content, so only fragments that touch a *run* may offer any: a gap
        // fragment's removals never enter the matching, and go straight to `unexplained` below —
        // a staged removal cannot be claimed by a same-text stranger between the runs.
        let runs = hunk.changeRuns
        let (runTouching, gapOnly) = relevant.reduce(into: ([DiffHunk](), [DiffHunk]())) { split, fragment in
            if runs.contains(where: { regions(worktreeRegion(of: $0), touches: worktreeRegion(of: fragment)) }) {
                split.0.append(fragment)
            } else {
                split.1.append(fragment)
            }
        }
        var pending = runTouching.flatMap { fragment in
            fragment.lines.filter { $0.kind == .removal }.map { (fragment: fragment, line: $0) }
        }
        var viewed: Set<Int> = []
        for line in hunk.lines {
            switch line.kind {
            case .addition:
                if let number = line.newNumber, !unstagedAdditions.contains(number) {
                    viewed.insert(line.id)
                }

            case .removal:
                if let index = pending.firstIndex(where: { $0.line.text == line.text }) {
                    pending.remove(at: index)
                } else {
                    viewed.insert(line.id)
                }

            case .context, .noNewline:
                break
            }
        }
        // A leftover run-touching fragment whose own addition lands exactly where the hunk's own
        // addition already sits is a stale version of that same edit — a second stage over one
        // already staged, which the run's own partial-stage checkbox already says (ADR-009).
        // Filtered here, after the matching above, so `viewed` is untouched by it: it is neither
        // content the display explains nor content with nowhere else to appear.
        let hunkAdditionPositions = Set(hunk.lines.lazy.filter { $0.kind == .addition }.compactMap(\.newNumber))
        let leftover = pending.filter { entry in
            !entry.fragment.lines.contains {
                $0.kind == .addition && $0.newNumber.map(hunkAdditionPositions.contains) == true
            }
        }
        let unexplained = leftover + gapOnly.flatMap { fragment in
            fragment.lines.filter { $0.kind == .removal }.map { (fragment: fragment, line: $0) }
        }
        return Explanation(viewedLines: viewed, unexplained: unexplained)
    }

    /// The two answers a hunk's mark bookkeeping needs, from one `explain` pass so they cannot
    /// disagree about what "explains" means (ADR-009).
    package static func marks(
        of hunk: DiffHunk,
        alignedBy unstaged: [DiffHunk]
    ) -> (viewedLines: Set<Int>, hasResidue: Bool) {
        let explanation = explain(hunk, alignedBy: unstaged)
        return (explanation.viewedLines, !explanation.unexplained.isEmpty)
    }

    /// A fragment removal that matches nothing is index residue and unmarks no line — the
    /// mark-bookkeeping half of `explain(_:alignedBy:)`.
    package static func viewedLineIDs(of hunk: DiffHunk, alignedBy unstaged: [DiffHunk]) -> Set<Int> {
        explain(hunk, alignedBy: unstaged).viewedLines
    }

    /// Whether `other` leaves anything of `region` unaccounted for. Either may be empty — a
    /// pure deletion is a position, not a span — and a position on the boundary counts as
    /// touching: partial credit does not exist at the hunk atom, so the ambiguous case has to
    /// read unviewed (ADR-009).
    static func regions(_ region: Range<Int>, touches other: Range<Int>) -> Bool {
        if region.isEmpty || other.isEmpty {
            return other.lowerBound <= region.upperBound && other.upperBound >= region.lowerBound
        }
        return other.lowerBound < region.upperBound && other.upperBound > region.lowerBound
    }

    // MARK: - Index-only content no display hunk reaches

    /// Every display hunk's `Explanation.unexplained`, for fragments no hunk touches at all
    /// included — the whole-file and no-display-hunks-yet cases, where nothing could explain
    /// anything. One shared rule for what "explains" means, so the mark bookkeeping and this
    /// row can never disagree about the same fragment.
    ///
    /// Regrouped back into one entry per fragment, in the fragment's own line order, because a
    /// pseudo-hunk is built one per fragment (`WorkingTreeMarks.withResidueHunks`).
    package static func residueLines(
        fragments: [DiffHunk],
        against display: [DiffHunk]
    ) -> [(fragment: DiffHunk, lines: [DiffLine])] {
        // A fragment no display hunk's region touches never enters any hunk's own explanation,
        // `display.isEmpty` included — nothing could claim it, so its removals are residue whole.
        let untouched = fragments.filter { fragment in
            !display.contains { regions(worktreeRegion(of: $0), touches: worktreeRegion(of: fragment)) }
        }
        var unexplained = untouched.flatMap { fragment in
            fragment.lines.filter { $0.kind == .removal }.map { (fragment: fragment, line: $0) }
        }
        for hunk in display {
            unexplained += explain(hunk, alignedBy: fragments).unexplained
        }
        return group(unexplained)
    }

    private static func group(
        _ pairs: [(fragment: DiffHunk, line: DiffLine)]
    ) -> [(fragment: DiffHunk, lines: [DiffLine])] {
        var order: [Int] = []
        var byFragment: [Int: (fragment: DiffHunk, lines: [DiffLine])] = [:]
        for (fragment, line) in pairs {
            if byFragment[fragment.id] == nil {
                order.append(fragment.id)
                byFragment[fragment.id] = (fragment, [])
            }
            byFragment[fragment.id]?.lines.append(line)
        }
        return order.compactMap { byFragment[$0] }
    }

    // MARK: - The splice

    /// Where a worktree-side region sits in the index, and what the region grew to on the way.
    ///
    /// Outside the unstaged hunks the index and the worktree correspond line for line, so a
    /// boundary that falls between them maps exactly. A boundary that falls *inside* one has no
    /// counterpart at all, so the region swallows that hunk whole: deterministic, and the
    /// direction that leaves the index consistent over everything the mark touched.
    package static func indexRegion(
        of worktree: Range<Int>,
        alignedBy unstaged: [DiffHunk]
    ) -> (index: Range<Int>, worktree: Range<Int>) {
        var lowerShift = 0
        var upperShift = 0
        var widened = worktree
        var lower: Int?
        var upper: Int?

        for hunk in unstaged {
            let theirs = worktreeRegion(of: hunk)
            let mine = baseRegion(of: hunk)
            // Lines only the index holds sit at a position rather than over a span. One exactly
            // on the region's boundary belongs to the region — which is what lets re-marking a
            // hunk flush stale index residue out (ADR-009).
            let isPosition = theirs.isEmpty

            if theirs.upperBound <= worktree.lowerBound,
               !(isPosition && theirs.lowerBound == worktree.lowerBound) {
                lowerShift += mine.count - theirs.count
            } else if theirs.lowerBound < worktree.lowerBound, theirs.upperBound > worktree.lowerBound {
                widened = min(widened.lowerBound, theirs.lowerBound) ..< widened.upperBound
                lower = min(lower ?? mine.lowerBound, mine.lowerBound)
            }

            if theirs.upperBound <= worktree.upperBound {
                upperShift += mine.count - theirs.count
            } else if theirs.lowerBound < worktree.upperBound {
                widened = widened.lowerBound ..< max(widened.upperBound, theirs.upperBound)
                upper = max(upper ?? mine.upperBound, mine.upperBound)
            }
        }

        let start = lower ?? (worktree.lowerBound + lowerShift)
        let end = max(start, upper ?? (worktree.upperBound + upperShift))
        return (start..<end, widened)
    }

    /// The hunk's region as the index should hold it when exactly `staged` of its change
    /// lines are taken (ADR-009): context stays, an addition is present iff staged, a
    /// removal's content stays present iff *not* staged. Rebuilding the whole region is
    /// deliberate — it flushes gap residue exactly as a whole-hunk mark does, one rule for
    /// every mark size.
    ///
    /// Content comes from the real `worktree` and `head` bytes by line number, never from
    /// `DiffLine.text` — the display decode is lenient on purpose, and a file this app
    /// cannot decode must still round-trip through the index unchanged. The final-newline
    /// state rides with whichever file's last line ends the construction. `nil` when a
    /// number points outside its file: the hunk no longer matches reality, and a mark must
    /// refuse rather than guess (ADR-009).
    package static func constructed(
        of hunk: DiffHunk,
        staging staged: Set<Int>,
        worktree: Lines,
        head: Lines
    ) -> Lines? {
        var lines: [Data] = []
        var isNewlineTerminated = true
        for line in hunk.lines {
            switch line.kind {
            case .context, .addition:
                guard line.kind == .context || staged.contains(line.id) else { continue }
                guard let number = line.newNumber,
                      worktree.lines.indices.contains(number - 1) else { return nil }
                lines.append(worktree.lines[number - 1])
                isNewlineTerminated = number == worktree.lines.count
                    ? worktree.isNewlineTerminated
                    : true

            case .removal:
                guard !staged.contains(line.id) else { continue }
                guard let number = line.oldNumber,
                      head.lines.indices.contains(number - 1) else { return nil }
                lines.append(head.lines[number - 1])
                isNewlineTerminated = number == head.lines.count
                    ? head.isNewlineTerminated
                    : true

            case .noNewline:
                // Carried by the sides themselves: the marker only ever restates what the
                // origin file's own termination already says.
                continue
            }
        }
        return Lines(lines: lines, isNewlineTerminated: isNewlineTerminated)
    }

    /// A run of lines, terminated as it was in the file it came from — only a file's *last*
    /// line can be unterminated, so any earlier slice is.
    package static func slice(_ lines: Lines, _ region: Range<Int>) -> Lines {
        let bounded = region.clamped(to: 0..<lines.lines.count)
        return Lines(
            lines: Array(lines.lines[bounded]),
            isNewlineTerminated: bounded.upperBound == lines.lines.count ? lines.isNewlineTerminated : true
        )
    }

    /// `replacement` in place of `region`, every byte outside it untouched. The final-newline
    /// state is part of that: only a splice that reaches the end of the file may change it, and
    /// only when it puts something there.
    package static func spliced(_ index: Lines, replacing region: Range<Int>, with replacement: Lines) -> Lines {
        let bounded = region.clamped(to: 0..<index.lines.count)
        var lines = index.lines
        lines.replaceSubrange(bounded, with: replacement.lines)
        var isNewlineTerminated = index.isNewlineTerminated
        if bounded.upperBound == index.lines.count {
            // A splice that puts something at the end hands the state to what it put. One that
            // takes the tail away leaves a line that *was* terminated where it stood, so the
            // removed tail's missing newline must not follow it.
            isNewlineTerminated = replacement.lines.isEmpty ? true : replacement.isNewlineTerminated
        }
        return Lines(lines: lines, isNewlineTerminated: isNewlineTerminated)
    }
}
