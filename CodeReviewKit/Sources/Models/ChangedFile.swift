public struct ChangedFile: Identifiable, Equatable, Sendable {
    /// Repository-relative path on the new side. For a deletion this is the path the
    /// file had before it was removed, which is what the reviewer is looking for.
    public let path: String
    public let change: FileChange
    public private(set) var diff: FileDiff
    /// The whole index entry equals the whole worktree entry — content *and* mode, which is
    /// what makes a hunkless file's mark derivable and a bare `chmod` read as in-progress
    /// rather than complete (ADR-009).
    public var isViewed: Bool

    public var id: String { path }

    public init(path: String, change: FileChange, diff: FileDiff, isViewed: Bool = false) {
        self.path = path
        self.change = change
        self.diff = diff
        self.isViewed = isViewed
    }

    public var name: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// A binary file and an edit-less rename have none, which is why so much of the review
    /// surface has to treat "no hunks" as an ordinary case rather than an impossible one.
    public var hunks: [DiffHunk] {
        guard case let .text(hunks) = diff else { return [] }
        return hunks
    }

    /// The optimistic half of a mark: the seam has already written the index, so this is the
    /// value the next emission will carry — applied here so the checkbox does not wait a
    /// subprocess round trip for it. `nil` means every hunk of the file.
    package mutating func setViewed(_ viewed: Bool, ofHunk id: DiffHunk.ID? = nil) {
        guard case .text(var hunks) = diff, !hunks.isEmpty else {
            // A binary blob or an edit-less rename is one unit: the file flag *is* the mark.
            isViewed = viewed
            return
        }
        for index in hunks.indices where id == nil || hunks[index].id == id {
            hunks[index].viewedLines = viewed ? hunks[index].changeLineIDs : []
            // Any mark over the hunk's region flushes the gap residue with it, whichever way it
            // goes: staged takes the worktree's gap, unstaged takes `HEAD`'s (ADR-009).
            hunks[index].hasIndexResidue = false
        }
        diff = .text(hunks)
        // The mode bit rides the file's first marked region and its last (ADR-009), so after a
        // write all-hunks-viewed and whole-entry equality coincide.
        isViewed = hunks.allSatisfy(\.isViewed)
    }

    /// The run-sized form (ADR-009). Bounds-guarded rather than trusting the index: a mark can
    /// land after a redelivery reshaped the hunk, and a stale apply must drop silently — the
    /// next emission speaks — never crash or flip a stranger.
    package mutating func setViewed(_ viewed: Bool, ofRun run: Int, inHunk id: DiffHunk.ID) {
        guard case .text(var hunks) = diff,
              let index = hunks.firstIndex(where: { $0.id == id }),
              hunks[index].changeRuns.indices.contains(run) else { return }
        let runLines = hunks[index].changeLineIDs(in: hunks[index].changeRuns[run])
        apply(viewed, toLines: Set(runLines), ofHunk: index, in: &hunks)
    }

    /// The line-sized form (ADR-009): the optimistic half of a line mark. Guarded the same way —
    /// ids that no longer name change lines drop the apply silently.
    package mutating func setViewed(_ viewed: Bool, ofLines ids: Set<Int>, inHunk id: DiffHunk.ID) {
        guard case .text(var hunks) = diff,
              let index = hunks.firstIndex(where: { $0.id == id }),
              !ids.isEmpty, ids.isSubset(of: Set(hunks[index].changeLineIDs)) else { return }
        apply(viewed, toLines: ids, ofHunk: index, in: &hunks)
    }

    /// The one write both region forms make: a run mark and a line mark differ in which lines they
    /// name, never in what marking them means (ADR-009).
    private mutating func apply(
        _ viewed: Bool,
        toLines ids: Set<Int>,
        ofHunk index: Int,
        in hunks: inout [DiffHunk]
    ) {
        var viewedLines = Set(hunks[index].viewedLines)
        if viewed {
            viewedLines.formUnion(ids)
        } else {
            viewedLines.subtract(ids)
        }
        hunks[index].viewedLines = viewedLines.sorted()
        hunks[index].hasIndexResidue = false
        diff = .text(hunks)
        isViewed = hunks.allSatisfy(\.isViewed)
    }

    /// Every hunk is index residue, so nothing on disk holds any of this file's change — there is
    /// nothing here for an edit to reach, whole-file ones included (ADR-007).
    package var isWhollyIndexResidue: Bool {
        !hunks.isEmpty && hunks.allSatisfy(\.isIndexResidue)
    }

    /// Why a remark typed into this file at line 1 has nowhere to land, and `nil` when it has
    /// (ADR-010). A whole-file edit needs no hunk, so the file's own shape is the whole of the test.
    package var wholeFileEditRefusal: ReviewError? {
        guard change != .deleted else {
            return .editRefused(path: path, reason: "it is deleted in the working tree.")
        }
        guard case .text = diff else {
            return .editRefused(path: path, reason: "it holds no text this app can edit.")
        }
        guard !isWhollyIndexResidue else {
            return .editRefused(
                path: path,
                reason: "it is staged content the working tree no longer has; mark it to clear it."
            )
        }
        return nil
    }
}

public enum FileChange: Equatable, Sendable {
    case added
    case modified
    case deleted
    case renamed(from: String)
    case copied(from: String)

    /// Mirrors `git diff --name-status`.
    public var letter: String {
        switch self {
        case .added: "A"
        case .modified: "M"
        case .deleted: "D"
        case .renamed: "R"
        case .copied: "C"
        }
    }

    public var sourcePath: String? {
        switch self {
        case let .renamed(from), let .copied(from): from
        case .added, .modified, .deleted: nil
        }
    }
}

public enum FileDiff: Equatable, Sendable {
    case text([DiffHunk])
    /// Listed in the file tree, deliberately not rendered as text.
    case binary
    /// The file changed, and the host withheld the text of the change — GitHub does that for a
    /// binary blob and for an oversized patch alike, and does not say which. Distinct from
    /// `.binary` because that is a claim about the file, and this is one about the answer. Listed
    /// like a binary and marked whole, since it has no region to address (ADR-009).
    case unavailable
}

public struct DiffHunk: Identifiable, Equatable, Sendable {
    /// Position within its file, 0-based. Unique per file, which is all `ForEach` needs.
    public let id: Int
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    /// Text git appends after the closing `@@` — usually the enclosing declaration.
    public let heading: String
    public let lines: [DiffLine]
    /// The ids of the `+`/`-` lines whose change the index already holds — the hunk's one stored
    /// mark fact (ADR-009). Sorted, so the value and the JSON it encodes to are
    /// deterministic; `viewedRuns` and `isViewed` are derived from it, never stored beside it.
    public var viewedLines: [Int]
    /// Index-only content the hunk contains but no run claims — staged bytes nobody reviewed
    /// residue. It poisons the hunk rather than hiding in it: every run reads unviewed while it
    /// is set, so the family renders whole and any mark flushes it (ADR-009).
    public var hasIndexResidue: Bool
    /// This whole hunk *is* index residue — staged content the working tree does not have, with
    /// no display hunk of its own to carry it. A pseudo-hunk assembled for rendering, never
    /// spliced into and never viewed (ADR-009).
    public var isIndexResidue: Bool

    public init(
        id: Int,
        oldStart: Int,
        oldCount: Int,
        newStart: Int,
        newCount: Int,
        heading: String,
        lines: [DiffLine],
        viewedLines: [Int] = [],
        hasIndexResidue: Bool = false,
        isIndexResidue: Bool = false
    ) {
        self.id = id
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.heading = heading
        self.lines = lines
        self.viewedLines = viewedLines
        self.hasIndexResidue = hasIndexResidue
        self.isIndexResidue = isIndexResidue
    }

    /// The `@@ -1,4 +1,6 @@` banner, rebuilt rather than kept verbatim so it renders
    /// identically no matter which side produced the diff.
    public var header: String {
        "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@"
    }

    /// The new-side line this hunk's first change sits on. Survives a re-read at another
    /// context, which the positional `id` does not (ADR-003).
    package var anchorLine: Int {
        guard let change = lines.firstIndex(where: { $0.kind == .addition || $0.kind == .removal })
        else { return newStart }
        return newSideLine(before: change)
    }

    /// Where the new side stands at `index` for a line with no number of its own: a removal sits
    /// after the last numbered line before it. Shared by both anchors and the caret (ADR-003).
    package func newSideLine(before index: Int) -> Int {
        lines[..<index].compactMap(\.newNumber).last.map { $0 + 1 } ?? newStart
    }
}

public struct DiffLine: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case context
        case addition
        case removal
        /// git's `\ No newline at end of file`. Kept rather than dropped: it changes
        /// what the file actually contains, so a reviewer needs to see it.
        case noNewline
    }

    /// Position within its hunk, 0-based.
    public let id: Int
    public let kind: Kind
    /// Line number on the old side, `nil` for additions and the no-newline marker.
    public let oldNumber: Int?
    /// Line number on the new side, `nil` for removals and the no-newline marker.
    public let newNumber: Int?
    /// Content without git's leading marker character.
    public let text: String

    public init(id: Int, kind: Kind, oldNumber: Int?, newNumber: Int?, text: String) {
        self.id = id
        self.kind = kind
        self.oldNumber = oldNumber
        self.newNumber = newNumber
        self.text = text
    }
}
