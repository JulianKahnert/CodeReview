import SwiftUI

/// Draws its `Input` as one selectable `Text`, so a drag selects across lines and ⌘C copies
/// plain code — in as few as SwiftUI will draw, which for a body over `drawBudget` is more than
/// one. Row tints are painted behind it at `height / lineCount`, which holds while every line is
/// one unwrapped line in one font — a fallback glyph (emoji) makes its line taller and shifts
/// every tint below it.
///
/// Wrapping is out: a `TextRenderer` could read the real line positions, but macOS ignores it
/// as soon as `textSelection` is enabled, and selection is not negotiable here.
public struct CodeView: View {
    private let input: Input
    @Environment(\.font) private var font
    /// What the text came out as, which is the only thing that can say how many pieces it has to
    /// be drawn in — see `pieceCount(ofTextSized:lines:)`.
    @State private var measured: CGSize = .zero

    public init(_ input: Input) {
        self.input = input
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            // Flat and flexible: the stack is never narrower than the width proposed to it while
            // the text keeps its own, so the tints below span whichever is wider.
            Color.clear.frame(height: 0)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(input.pieces(pieces).enumerated()), id: \.offset) { piece in
                    Text(piece.element)
                        .font(font ?? .body.monospaced())
                        .textSelection(.enabled)
                        // Never shrink to a smaller proposal: a folding container clips the view
                        // instead, so the tints below keep sitting under their lines while its
                        // height animates.
                        .fixedSize()
                }
            }
            // The stack's own size, not the container's: the split is worked out from what the
            // text measures, and a piece is a whole number of rows, so splitting cannot change it.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { measured = $0 }
        }
        .background(alignment: .topLeading) {
            Canvas { context, size in
                let lineHeight = size.height / CGFloat(input.lineCount)
                let scale = context.environment.displayScale
                for (line, color) in input.lineBackgrounds {
                    let row = CGRect.row(line, height: lineHeight, width: size.width, scale: scale)
                    context.fill(Path(row), with: .color(color))
                }
            }
        }
    }

    private var pieces: Int {
        Self.pieceCount(ofTextSized: measured, lines: input.lineCount)
    }

    /// SwiftUI lays a `Text` out at any size and draws one right up to `drawBudget` square
    /// points — past that it draws nothing at all, which a deleted file long enough to reach it
    /// showed as tints and line numbers with no code between them (issue #151). A body over the
    /// budget is drawn in as many stacked texts as it takes to bring each one under it.
    ///
    /// The cost is the selection: a drag crosses a piece boundary no more than it crosses a hunk
    /// , so the count is the smallest the budget allows and one for every body under it.
    static func pieceCount(ofTextSized size: CGSize, lines: Int) -> Int {
        let area = size.width * size.height
        guard area > drawBudget else { return 1 }
        return min(lines, Int((area / drawBudget).rounded(.up)))
    }

    /// 2²⁶ square points (67_108_864), measured on macOS 26: a text of 4163 × 16000 is drawn
    /// and one of 4195 × 16000 comes out blank.
    static let drawBudget: CGFloat = 67_108_864
}

#Preview {
    let text = {
        var text = AttributedString("""
        let account = await accountStatus()
        do {
            let syncEngine = try engine()
        }
        """)
        for keyword in ["let", "await", "do", "try"] {
            if let range = text.range(of: keyword) {
                text[range].foregroundColor = .purple
            }
        }
        if let range = text.range(of: "account") {
            text[range].backgroundColor = Color.green.opacity(0.4)
        }
        return text
    }()
    CodeView(.init(
        text: text,
        lineBackgrounds: [0: Color.green.opacity(0.15), 1: Color.green.opacity(0.15), 2: Color.red.opacity(0.15)]
    ))
    .padding()
}
