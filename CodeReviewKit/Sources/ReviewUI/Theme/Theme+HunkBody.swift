import SwiftUI

extension Theme.Colors {
    /// Builds the hunk body as one selectable text plus per-line row tints.
    /// Each line stays in its own UTF-16 offsets, and every line is terminated.
    func codeInput(for lines: [HunkContent.Line]) -> CodeView.Input {
        var text = AttributedString()
        var tints: [Int: Color] = [:]
        for (index, line) in lines.enumerated() {
            text += attributedCode(
                line.line.text.withoutRowBreaks,
                runs: line.tokens,
                emphasis: line.emphasis,
                on: line.line.kind
            )
            text += AttributedString("\n")
            let tint = lineBackground(for: line.line.kind)
            if tint != .clear {
                tints[index] = tint
            }
        }
        return CodeView.Input(text: text, lineBackgrounds: tints)
    }

    /// Builds the gutter rows that stand beside those lines (ADR-008).
    func gutter(for lines: [HunkContent.Line]) -> CodeGutter {
        CodeGutter(rows: lines.map { line in
            let tone = gutterBackground(for: line.line.kind)
            return CodeGutter.Row(
                oldNumber: line.line.oldNumber,
                newNumber: line.line.newNumber,
                background: tone == .clear ? nil : tone,
                comment: line.commentCount > 0
                    ? CodeGutter.Marker(color: commentMarker(hasDraft: line.hasDraft), isResolved: line.commentsResolved)
                    : nil
            )
        })
    }
}

extension Theme {
    /// What a judged line is covered with. Painted rather than applied as row opacity: a hunk's
    /// body is one view now, so there is no per-line view left to fade (ADR-009).
    var judgedVeil: Color {
        colors.paneBackground.opacity(1 - metrics.viewedDimming)
    }
}

private extension String {
    /// Core Text starts a paragraph on these scalars, so they are neutralised in-body.
    static let rowBreaks: Set<Unicode.Scalar> = ["\u{0A}", "\u{0C}", "\u{0D}", "\u{85}", "\u{2028}", "\u{2029}"]

    /// Replaced with spaces so the line keeps its UTF-16 width for token and emphasis offsets.
    var withoutRowBreaks: String {
        guard unicodeScalars.contains(where: Self.rowBreaks.contains) else { return self }
        var units: [UInt16] = []
        units.reserveCapacity(utf16.count)
        for scalar in unicodeScalars {
            if Self.rowBreaks.contains(scalar) {
                units += [UInt16](repeating: 0x20, count: String(scalar).utf16.count)
            } else {
                units += String(scalar).utf16
            }
        }
        return String(decoding: units, as: UTF16.self)
    }
}
