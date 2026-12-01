import Foundation
import Models
import SourceLexing

/// One insert-mode session: the whole file, read through the seam and opened at the highlighted
/// hunk — or at line 1 from a file row. The captured range and original lines are the byte
/// precondition `write(_:.text(_:))` verifies at commit — where a live update underneath gets
/// resolved (ADR-010).
struct EditSession: Equatable, Sendable {
    /// Distinct from ordinary TODOs, so tooling can target review-generated ones (see
    /// *Edit while reviewing*).
    static let todoMarker = "TODO(review):"

    /// Counts sessions, never reused: it is what makes the editor row's id per-session, so
    /// SwiftUI builds a fresh text view for each one (ADR-010).
    let serial: Int
    let path: String
    /// `nil` for a file-anchored session, opened at line 1 rather than at a hunk (ADR-010).
    let hunkID: DiffHunk.ID?
    /// The hunk's own new-side lines as they stood when the session opened — never shown, and
    /// never the edit's precondition: `liveHunkID(in:)`'s only reader, since the buffer and the
    /// commit are the whole file's now (ADR-010).
    private let capturedSlice: [String]
    /// 1-based whole-file lines the buffer replaces, half-open — the file's own extent, whatever
    /// hunk it was opened at (ADR-010).
    let lines: Range<Int>
    let originalLines: [String]
    var buffer: String
    /// Line index within the buffer the caret starts on — its end for a marker session,
    /// right after the marker (ADR-010).
    let cursorLine: Int
    /// `cursorLine` as the file's own 1-based line number, for the card's gutter to scroll to.
    let anchorLine: Int
    /// `nil` for a plain edit session — what lets the commit tell a bare marker apart
    /// from a typed instruction (ADR-010).
    let markerLine: String?
    let markerLineIndex: Int?
    let hasTrailingNewline: Bool

    /// `anchor` is the line the session opens at — line-mode's cursor, absent in hunk-mode,
    /// where the hunk's first change is the anchor (ADR-010). `content` is the file the seam
    /// answered `read` with; `nil` when the hunk has no new side to put a cursor into.
    init?(
        file: ChangedFile,
        hunk: DiffHunk,
        todo: Bool,
        at anchor: DiffLine.ID? = nil,
        serial: Int,
        content: FileText
    ) {
        let slice = hunk.lines.compactMap { $0.kind == .context || $0.kind == .addition ? $0.text : nil }
        guard !slice.isEmpty else { return nil }

        self.serial = serial
        path = file.path
        hunkID = hunk.id
        capturedSlice = slice
        lines = 1 ..< content.lines.count + 1
        originalLines = content.lines
        hasTrailingNewline = content.hasTrailingNewline

        // The anchored line's own new-side number where there is one, else the hunk's first
        // change — `DiffHunk.anchorLine`'s rule, generalised to a specific cursor (ADR-003).
        let openingLine: Int = if let anchor, let index = hunk.lines.firstIndex(where: { $0.id == anchor }) {
            hunk.lines[index].newNumber ?? hunk.newSideLine(before: index)
        } else {
            hunk.anchorLine
        }
        let change = openingLine - 1

        if todo {
            let insertAt = min(max(change, 0), content.lines.count)
            // The line the marker is inserted above — read from the file itself now, so a
            // removal's own indentation is exactly the line that took its place (ADR-010).
            let indentationSource = content.lines.indices.contains(insertAt) ? content.lines[insertAt] : ""
            let indentation = indentationSource.prefix { $0 == " " || $0 == "\t" }
            let token = CommentSyntax.lineToken(for: SourceLanguage(path: path))
            let marker = "\(indentation)\(token) \(Self.todoMarker) "
            var seeded = content.lines
            seeded.insert(marker, at: insertAt)
            buffer = seeded.joined(separator: "\n")
            cursorLine = insertAt
            markerLine = marker
            markerLineIndex = insertAt
        } else {
            buffer = content.lines.joined(separator: "\n")
            cursorLine = content.lines.isEmpty ? 0 : min(max(change, 0), content.lines.count - 1)
            markerLine = nil
            markerLineIndex = nil
        }
        anchorLine = cursorLine + 1
    }

    /// The file-anchored session, opened from a file row at line 1 (ADR-010). Whether the file can
    /// take one at all is `ChangedFile.wholeFileEditRefusal`, because the refusal is reported
    /// rather than swallowed.
    init(file: ChangedFile, todo: Bool, serial: Int, content: FileText) {
        self.serial = serial
        path = file.path
        hunkID = nil
        capturedSlice = []
        lines = 1 ..< content.lines.count + 1
        originalLines = content.lines
        hasTrailingNewline = content.hasTrailingNewline
        if todo {
            // No indentation: there is no line above line 1 to copy any from (ADR-010).
            let marker = "\(CommentSyntax.lineToken(for: SourceLanguage(path: path))) \(Self.todoMarker) "
            var seeded = content.lines
            seeded.insert(marker, at: 0)
            buffer = seeded.joined(separator: "\n")
            cursorLine = 0
            markerLine = marker
            markerLineIndex = 0
        } else {
            buffer = content.lines.joined(separator: "\n")
            cursorLine = 0
            markerLine = nil
            markerLineIndex = nil
        }
        anchorLine = cursorLine + 1
    }

    /// Anchored at line 1 rather than at a hunk, which is what makes its row the first thing the
    /// card scrolls to and the exit rule that lands on the diff read `isFileAnchored` (ADR-010).
    var isFileAnchored: Bool { hunkID == nil }

    /// A UTF-16 offset into the buffer, resolved here rather than in the editor view so the
    /// view is handed a plain number.
    var initialCaretOffset: Int {
        let lines = buffer.components(separatedBy: "\n")
        let line = cursorLine.clamped(to: 0...max(lines.count - 1, 0))
        var offset = lines.prefix(line).reduce(0) { $0 + $1.utf16.count + 1 }
        if markerLineIndex != nil, lines.indices.contains(line) {
            offset += lines[line].utf16.count
        }
        return offset
    }

    /// Matched by the captured slice's content, not by the captured id: removing an earlier hunk
    /// renumbers the survivors, so the positional id would name the wrong banner. `nil`
    /// when no hunk shows the captured slice — the card then shows no hunk header.
    func liveHunkID(in file: ChangedFile?) -> DiffHunk.ID? {
        guard let file, file.path == path, let hunkID else { return nil }
        func matches(_ hunk: DiffHunk) -> Bool {
            hunk.lines.compactMap { line in
                line.kind == .context || line.kind == .addition ? line.text : nil
            } == capturedSlice
        }
        // The captured id wins while its content still matches, so a twin hunk
        // cannot steal the editor from the one the session actually opened over.
        if let own = file.hunks.first(where: { $0.id == hunkID }), matches(own) {
            return own.id
        }
        return file.hunks.first(where: matches)?.id
    }

    /// The edit this session commits, or `nil` when leaving insert should write
    /// nothing: an untouched buffer, or a bare marker with no instruction after it.
    func commitEdit() -> FileEdit? {
        let bufferLines = buffer.components(separatedBy: "\n")
        guard bufferLines != originalLines, !isBareMarker(bufferLines), !isBlankInsertion else { return nil }
        return FileEdit(
            path: path,
            lines: lines,
            replacement: bufferLines,
            expecting: originalLines,
            hasTrailingNewline: hasTrailingNewline
        )
    }

    /// A genuinely empty file's *untouched* state, whatever hunk the session opened from: `[""]`
    /// does not equal the empty precondition the guard above compares against.
    private var isBlankInsertion: Bool {
        originalLines.isEmpty && buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A marker with no instruction helps no one (ADR-010). Trailing whitespace is not an
    /// instruction: the seeded marker line already ends in a space.
    private func isBareMarker(_ bufferLines: [String]) -> Bool {
        guard let markerLine, let markerLineIndex,
              bufferLines.count == originalLines.count + 1,
              bufferLines.indices.contains(markerLineIndex)
        else { return false }
        var rest = bufferLines
        let typed = rest.remove(at: markerLineIndex)
        return rest == originalLines
            && Self.droppingTrailingWhitespace(typed) == Self.droppingTrailingWhitespace(markerLine)
    }

    private static func droppingTrailingWhitespace(_ line: String) -> Substring {
        var line = Substring(line)
        while line.last?.isWhitespace == true {
            line.removeLast()
        }
        return line
    }
}
