import Models
import SourceLexing

/// Memoised per-hunk derivations — the lexer's token runs and the intra-line emphasis — and the
/// shaped rows `hunkContents` builds from them. `hunkContents` re-shapes on every state read, and
/// each derivation uncached would cost an O(file) walk per body pass. The hunk-level runs share one
/// key, because they are always asked for together and hashing the hunk is the expensive part of a
/// hit. A pure function's memo, so it takes no part in state equality and no `TestStore` assertion
/// sees it.
final class HunkRunCache: Equatable {
    /// Everything one hunk's rows need beyond the lines themselves, keyed by line. `tokens` is
    /// empty for `.plain`; `emphasis` has no language at all, because a moved space matters in
    /// Markdown exactly as much as in source.
    struct Runs: Equatable, Sendable {
        var tokens: [DiffLine.ID: [TokenRun]] = [:]
        var emphasis: [DiffLine.ID: [Range<Int>]] = [:]

        static let none = Runs()
    }

    private struct Key: Hashable, Sendable {
        let path: String
        let hunk: DiffHunk.ID
        let digest: UInt64
    }

    /// No budget of ours: `NSCache` lets go under real memory pressure, which is the one signal
    /// a number picked here could never carry.
    private let hunks = MemoCache<Key, Runs>()

    /// One slot, because a keystroke replaces the buffer. What it saves is the reads *between*
    /// keystrokes: a scroll tick and a divider drag re-enter `hunkContents` too. Keyed by the
    /// text itself, so the slot *is* the comparison — and evictable like everything else.
    private let buffers = MemoCache<String, [TokenRun]>()

    /// Everything `hunkContents` reads. One slot rather than a keyed cache: the key carries the
    /// whole file, and hashing that costs as much as the answer it would look up.
    struct ContentKey: Equatable, Sendable {
        let file: ChangedFile
        let collapsed: Set<DiffFeature.HunkLocation>
        let splitHunks: Set<DiffHunk.ID>
        let threads: [ReviewThread]
        let anchor: String?
        let lineMode: LineCursor?
        let editedHunk: DiffHunk.ID?
        let marksInFlight: Set<String>
        let highlighted: DiffFeature.HunkLocation?
        let isFocused: Bool
        let tourStep: TourStep?

        struct LineCursor: Equatable, Sendable {
            let hunkID: DiffHunk.ID
            let cursor: DiffLine.ID
        }
    }

    /// Plain `var`s, no lock and no `Sendable`: every reader is synchronous, which rules out an
    /// actor, and a non-`Sendable` cache lets the compiler reject any read from another domain.
    private var contents: (key: ContentKey, value: [HunkContent])?
    private var contentResolutions = 0

    static func == (lhs: HunkRunCache, rhs: HunkRunCache) -> Bool { true }

    func contents(for key: ContentKey, build: () -> [HunkContent]) -> [HunkContent] {
        if let held = contents, held.key == key { return held.value }
        let value = build()
        contents = (key, value)
        contentResolutions += 1
        return value
    }

    /// How many times the rows were really rebuilt. Only the tests need it — the whole point of
    /// the slot is that this number does not move while the reviewer scrolls.
    var resolutionCount: Int { contentResolutions }

    func runs(of hunk: DiffHunk, in path: String, language: SourceLanguage) -> Runs {
        hunks.value(forKey: Key(path: path, hunk: hunk.id, digest: Self.digest(of: hunk))) {
            Runs(
                tokens: DiffSyntax.runs(of: hunk, language: language),
                emphasis: DiffEmphasis.ranges(of: hunk)
            )
        }
    }

    /// The insert buffer is the new side alone, so there is no counterpart to compare it against
    /// and nothing to emphasise — only the lex (ADR-010).
    func runs(inBuffer text: String, language: SourceLanguage) -> [TokenRun] {
        guard language != .plain else { return [] }
        return buffers.value(forKey: text) { DiffSyntax.runs(inBuffer: text, language: language) }
    }

    /// Whether this exact hunk has been resolved already — the one question the tests need and
    /// nothing else may ask, because an answer that varies is not state. Sound in one
    /// direction only: an entry that is *there* was lexed, while `NSCache` may always have let
    /// one go.
    func isMemoised(_ hunk: DiffHunk, in path: String) -> Bool {
        hunks[Key(path: path, hunk: hunk.id, digest: Self.digest(of: hunk))] != nil
    }

    /// Only the tests need this; a session's memo is otherwise only ever added to.
    func removeAll() {
        hunks.removeAll()
        buffers.removeAll()
        contents = nil
        contentResolutions = 0
    }

    /// FNV-1a over the lines as the diff carries them, trusted on a hit without comparing the text
    /// back: content-fingerprinting a hunk is what the marks store did before it was deleted
    /// (ADR-009), and the cost of a collision here is a wrong colour, not a wrong mark.
    private static func digest(of hunk: DiffHunk) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for line in hunk.lines {
            hash = mix(hash, line.kind.rawValue.utf8)
            hash = mix(hash, line.text.utf8)
        }
        return hash
    }

    private static func mix(_ hash: UInt64, _ bytes: String.UTF8View) -> UInt64 {
        var hash = hash
        for byte in bytes {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
        }
        // A tick per field, so "ab" followed by nothing cannot collide with "a" followed by "b".
        return (hash ^ 0xFF) &* 0x0000_0100_0000_01B3
    }
}
