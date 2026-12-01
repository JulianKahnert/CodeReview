import Foundation
import Models

/// One comment being written. Session state, not derived state: a live update must not rewrite what
/// the reviewer is typing — `EditSession`'s rule, for the surface that replaced it in a pull request.
struct CommentDraft: Equatable, Sendable {
    let target: Annotation.Target
    var body: String
    /// The lines under the prose, absent for a draft that is prose alone — `t`, and every reply.
    var suggestion: Suggestion?
    /// The proposal these words started from. Posting the draft takes that proposal out of the store.
    let proposalID: String?
    /// Counts the drafts this layer has opened, never reused: it is what makes the composer's row id
    /// per draft, so SwiftUI builds a fresh text view for each one (ADR-010).
    let serial: Int

    /// The lines the reviewer is proposing, and the ones they stand in for. `original` is what makes
    /// "nothing was changed" answerable, and it is the precondition the seam verifies.
    struct Suggestion: Equatable, Sendable {
        /// 1-based new-side lines, half-open.
        let lines: Range<Int>
        let original: [String]
        var buffer: String

        init(lines: Range<Int>, original: [String], buffer: String) {
            self.lines = lines
            self.original = original
            self.buffer = buffer
        }

        /// The block a refused draft comes back as — the same lines, holding what was sent.
        init(_ suggestion: Annotation.Suggestion) {
            self.init(
                lines: suggestion.lines,
                original: suggestion.original,
                buffer: suggestion.replacement.joined(separator: "\n")
            )
        }

        /// A hunk's new side, ready to be edited into a suggestion: exactly the `.context` and
        /// `.addition` lines, never "not a removal" — `.noNewline` is a line kind inside `lines[]`
        /// and must not become content. `nil` for a hunk with no new side to propose anything about.
        init?(seeding hunk: DiffHunk) {
            let slice = hunk.lines.compactMap { line in
                line.kind == .context || line.kind == .addition ? line.text : nil
            }
            guard !slice.isEmpty else { return nil }
            lines = hunk.newStart ..< hunk.newStart + slice.count
            original = slice
            buffer = slice.joined(separator: "\n")
        }

        /// What this block sends, or `nil` when the reviewer left the lines as they were: a
        /// suggestion to change nothing is the composer's equivalent of an untouched buffer (ADR-010).
        var resolved: Annotation.Suggestion? {
            let suggestion = Annotation.Suggestion(lines: lines, original: original, replacement: replacement)
            return suggestion.isUntouched ? nil : suggestion
        }

        /// The lines this block proposes. Emptied, it is GitHub's own delete form — *remove these* —
        /// where a block holding one blank line means "replace them with a blank one".
        private var replacement: [String] {
            guard buffer != original.joined(separator: "\n") else { return original }
            guard !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
            return buffer.components(separatedBy: "\n")
        }
    }

    init(
        target: Annotation.Target,
        body: String = "",
        suggestion: Suggestion? = nil,
        proposalID: String? = nil,
        serial: Int
    ) {
        self.target = target
        self.body = body
        self.proposalID = proposalID
        // A reply is a body and nothing else — GitHub's reply mutation takes no anchor, so there is
        // nowhere for a suggestion to hang. Neither has a whole-file remark: it names no lines.
        self.suggestion = {
            guard case .newThread = target else { return nil }
            return suggestion
        }()
        self.serial = serial
    }

    /// Which line the popover points at while this draft is open: a new thread's own, and for a
    /// reply the thread it answers, which the layer resolves. A whole-file remark has none, so the
    /// card hangs where a file-level thread's does.
    var line: Int? {
        guard case let .newThread(line) = target else { return nil }
        return line
    }

    /// What leaving the composer writes, or `nil` when it writes nothing: no prose and untouched
    /// lines is a draft with nothing in it.
    func annotation(in path: String) -> Annotation? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let suggestion = suggestion?.resolved
        guard !text.isEmpty || suggestion != nil else { return nil }
        return Annotation(path: path, target: target, text: text, suggestion: suggestion)
    }
}
