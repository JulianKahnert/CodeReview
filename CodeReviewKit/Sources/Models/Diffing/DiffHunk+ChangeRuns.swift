extension DiffHunk {
    /// One maximal stretch of `+`/`-` lines, delimited only by context lines — `git add -p`'s
    /// own split points, and one of the sizes a mark can take (ADR-009). Deliberately not `Codable`:
    /// a run is derived from the lines every time, never a stored fact.
    public struct ChangeRun: Identifiable, Equatable, Sendable {
        /// Position among the hunk's runs, 0-based — positional like `DiffHunk.id`, and as
        /// perishable across a re-read; `anchorLine` is the durable identity (ADR-003).
        public let id: Int
        /// The run's rows in the hunk's `lines`, trailing no-newline markers included.
        public let lineIndices: Range<Int>
        public let oldStart: Int
        public let oldCount: Int
        public let newStart: Int
        public let newCount: Int
        /// The new-side line the run's first change sits on (ADR-003, one level down).
        public let anchorLine: Int

        /// The run's own `@@ -1,4 +1,6 @@`, computed from its counts: git emits one per hunk, and a
        /// split hunk renders one part per run (ADR-009).
        public var header: String {
            "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@"
        }
    }

    /// The highlighted run's first change, else the hunk's — a split hunk is highlighted per run,
    /// so the hunk's own anchor would name the wrong sub-hunk (ADR-003).
    public func anchorLine(ofRun run: Int?) -> Int {
        guard let run else { return anchorLine }
        let runs = changeRuns
        return runs.indices.contains(run) ? runs[run].anchorLine : anchorLine
    }

    /// Every `+`/`-` line's id — what a line selection may address (ADR-009).
    public var changeLineIDs: [Int] {
        lines.filter { $0.kind == .addition || $0.kind == .removal }.map(\.id)
    }

    /// One run's slice of `changeLineIDs`.
    public func changeLineIDs(in run: ChangeRun) -> [Int] {
        lines[run.lineIndices]
            .filter { $0.kind == .addition || $0.kind == .removal }
            .map(\.id)
    }

    /// The hunk's changes are fully in the index — index and worktree agree over its region
    /// (ADR-009). Derived from `viewedLines`, which is the only mark fact stored, so the two
    /// cannot disagree (ADR-009).
    public var isViewed: Bool {
        guard !hasIndexResidue else { return false }
        let changes = changeLineIDs
        return !changes.isEmpty && Set(viewedLines).isSuperset(of: changes)
    }

    /// The same verdict one level down, aligned with `changeRuns` by construction (ADR-009).
    /// Residue reads every run unviewed: the family renders whole and `Space` flushes it, which
    /// is what the seam's poison meant when it emptied a stamp.
    public var viewedRuns: [Bool] {
        let runs = changeRuns
        guard !hasIndexResidue else { return runs.map { _ in false } }
        let viewed = Set(viewedLines)
        return runs.map { viewed.isSuperset(of: changeLineIDs(in: $0)) }
    }

    /// One run's verdict. Out-of-range answers with the hunk's own, which reads it as un-split:
    /// a run index can outlive the hunk it was taken from (ADR-009's safe direction). Named
    /// apart from `isViewed` on purpose: an overload of that name would shadow the property in
    /// every `\.isViewed` key path.
    public func isRunViewed(_ index: Int) -> Bool {
        let runs = viewedRuns
        guard runs.indices.contains(index) else { return isViewed }
        return runs[index]
    }

    /// A removal block directly followed by an addition block is one run — nothing unchanged
    /// separates them — and a no-newline marker rides with the line it qualifies, so it can
    /// neither open a run nor close one.
    public var changeRuns: [ChangeRun] {
        var runs: [ChangeRun] = []
        var start: Int?
        for (index, line) in lines.enumerated() {
            switch line.kind {
            case .addition, .removal:
                start = start ?? index

            case .noNewline:
                break

            case .context:
                if let start {
                    runs.append(changeRun(id: runs.count, over: start ..< index))
                }
                start = nil
            }
        }
        if let start {
            runs.append(changeRun(id: runs.count, over: start ..< lines.count))
        }
        return runs
    }

    /// A side with no lines of its own names the line it sits after (`IndexSplice.region`'s
    /// count == 0 convention) — read off the nearest preceding numbered line, or the header
    /// when the run opens the hunk. The header's own convention flips with its count: a
    /// zero-count side already names a position, a non-zero one names its first line.
    private func changeRun(id: Int, over indices: Range<Int>) -> ChangeRun {
        let run = lines[indices]
        let before = lines[..<indices.lowerBound]
        let oldCount = run.count(where: { $0.kind == .removal })
        let newCount = run.count(where: { $0.kind == .addition })
        let oldStart = run.first(where: { $0.kind == .removal })?.oldNumber
            ?? before.compactMap(\.oldNumber).last
            ?? (self.oldCount == 0 ? self.oldStart : self.oldStart - 1)
        let newStart = run.first(where: { $0.kind == .addition })?.newNumber
            ?? before.compactMap(\.newNumber).last
            ?? (self.newCount == 0 ? self.newStart : self.newStart - 1)
        return ChangeRun(
            id: id,
            lineIndices: indices,
            oldStart: oldStart,
            oldCount: oldCount,
            newStart: newStart,
            newCount: newCount,
            anchorLine: newSideLine(before: indices.lowerBound)
        )
    }
}
