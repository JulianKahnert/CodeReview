import Models
import SourceLexing
import SwiftUI

/// One part's lines, as the one selectable `Text` a drag can cross and ⌘C can copy. Nothing per
/// line is a view: the row tints are painted behind the text, and the numbers, the comment bubble,
/// the cursor strip and the veil over a judged line are drawn at that same row geometry.
///
/// Long lines scroll sideways and never wrap, so everything that is not code is pinned to the
/// viewport's leading edge with the code travelling underneath it.
struct HunkBodyView: View {
    let content: HunkContent
    /// The comments on this file, absent while the layer is closed — the popover hangs on the
    /// bubble of whichever line the state marked as its anchor (ADR-008).
    var comments: CommentContent?
    /// A commented line's bubble, reported rather than interpreted: the mouse's route to *that*
    /// remark, where `c` opens the file's list at its first.
    var onComments: (ReviewThread.ID?) -> Void = { _ in }
    var onCommentBodyChange: (String) -> Void = { _ in }
    var onCommentSuggestionChange: (String) -> Void = { _ in }
    @Environment(\.theme) private var theme
    /// The pinned block's own size, which the invisible click targets are positioned in. The
    /// drawing beside them needs none of it — a `Canvas` is handed its size.
    @State private var blockSize: CGSize = .zero
    /// Held by `@State`'s reference, not its value: the canvas fills it while it draws, and a
    /// memo that asked for a re-render would re-enter the very frame it is there to make cheap.
    @State private var resolvedText = GutterTextCache()

    var body: some View {
        // A part that resolved to no lines has no body to draw.
        if content.lines.isEmpty {
            EmptyView()
        } else {
            code
        }
    }

    private var code: some View {
        let input = theme.colors.codeInput(for: content.lines)
        let gutter = theme.colors.gutter(for: content.lines)
        precondition(gutter.rows.count == input.lineCount, "one gutter row per line")
        return HStack(alignment: .top, spacing: 0) {
            reservedBlock(gutter)
            CodeView(input)
        }
        .overlay(alignment: .topLeading) { veil(over: input.lineCount) }
        .overlay(alignment: .topLeading) { block(gutter) }
        // After the overlays, not before: an environment modifier reaches only what it wraps, and
        // the block's template measured in another font is a block that covers the first column.
        .font(theme.fonts.code)
    }

    /// What the pinned block is drawn into, laid out twice from the same two views so the block
    /// and the space it occupies cannot disagree about where the code starts.
    private func reservedBlock(_ gutter: CodeGutter) -> some View {
        HStack(spacing: 0) {
            // Zero height: left flexible it would stretch the whole body to whatever the pane
            // proposes, and the gutter's rows would then be taller than the lines they stand by.
            Color.clear.frame(width: barWidth, height: 0)
            // Hidden, so it joins no text selection, and fixed, so a tight proposal cannot
            // truncate it and slide the code out from under the numbers.
            Text(gutter.widthTemplate)
                .fixedSize()
                .hidden()
        }
    }

    /// Up to the numbers: the cursor bar's width and the gap after it, reserved whether or not
    /// this part is the one under the cursor (ADR-002).
    private var barWidth: CGFloat {
        theme.metrics.cursorWidth + theme.metrics.cursorGap
    }

    /// A judged part's lines step back so the ones still to read are what the eye lands on
    /// (ADR-009). A veil rather than row opacity: there is no per-line view left to fade.
    private func veil(over lineCount: Int) -> some View {
        Canvas { context, size in
            let lineHeight = size.height / CGFloat(lineCount)
            let scale = context.environment.displayScale
            for (index, line) in content.lines.enumerated() where line.isViewed {
                let row = CGRect.row(index, height: lineHeight, width: size.width, scale: scale)
                context.fill(Path(row), with: .color(theme.judgedVeil))
            }
        }
        // The code underneath has to stay selectable through it.
        .allowsHitTesting(false)
    }

    /// Everything beside the code, held against the viewport's leading edge and opaque, so a long
    /// line scrolls underneath the numbers rather than through them.
    private func block(_ gutter: CodeGutter) -> some View {
        reservedBlock(gutter)
            .frame(maxHeight: .infinity)
            .background(theme.colors.paneBackground)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { blockSize = $0 }
            .overlay(alignment: .topLeading) { drawing(gutter) }
            .overlay(alignment: .topLeading) { commentTargets(gutter) }
            // A drag that starts in the gutter selects nothing rather than reaching the code.
            .contentShape(.rect)
            .pinnedToLeadingEdge()
    }

    /// The numbers are drawn rather than laid out as a second `Text`: a second text would be
    /// measured independently of the selectable one and drift from it by a rounding step per line,
    /// while the canvas takes its row height from the very geometry the code's tints use.
    private func drawing(_ gutter: CodeGutter) -> some View {
        Canvas { context, size in
            let lineHeight = size.height / CGFloat(gutter.rows.count)
            let scale = context.environment.displayScale
            let advance = (size.width - barWidth) / CGFloat(gutter.widthTemplate.count)
            for (index, row) in gutter.rows.enumerated() {
                // From the very edge, not from `barWidth`: the cursor bar is painted over this
                // afterwards, and starting at the numbers would leave pane background beside it.
                let columns = CGRect.row(index, height: lineHeight, width: size.width, scale: scale)
                if let tone = row.background {
                    context.fill(Path(columns), with: .color(tone))
                }
                // Painted here as well as over the code: the block is opaque, so a veil drawn only
                // over the code would leave a judged line's numbers at full contrast.
                if content.lines[index].isViewed {
                    context.fill(Path(columns), with: .color(theme.judgedVeil))
                }
                context.draw(
                    resolvedText.numbers(gutter.text(forRow: index), in: context, of: theme),
                    at: CGPoint(x: barWidth, y: (CGFloat(index) + 0.5) * lineHeight),
                    anchor: .leading
                )
                guard let marker = row.comment else { continue }
                context.draw(
                    resolvedText.marker(marker, in: context, of: theme),
                    at: CGPoint(
                        x: barWidth + CGFloat(gutter.symbolColumn) * advance,
                        y: (CGFloat(index) + 0.5) * lineHeight
                    ),
                    anchor: .leading
                )
            }
            drawCursor(in: &context, height: size.height, lineHeight: lineHeight)
        }
    }

    /// Hunk-mode marks the whole body and line-mode only the row the cursor stands on: the part's
    /// own selection is what tells the two apart (ADR-009).
    private func drawCursor(in context: inout GraphicsContext, height: CGFloat, lineHeight: CGFloat) {
        func strip(from y: CGFloat, height: CGFloat, in color: Color) {
            let rect = CGRect(
                x: 0,
                y: y,
                width: theme.metrics.cursorWidth,
                height: height
            )
            context.fill(Path(rect), with: .color(color))
        }
        guard content.selection == .unselected else {
            strip(from: 0, height: height, in: theme.colors.cursor(for: content.selection))
            return
        }
        guard let index = content.lines.firstIndex(where: { $0.selection != .unselected }) else { return }
        strip(
            from: CGFloat(index) * lineHeight,
            height: lineHeight,
            in: theme.colors.cursor(for: content.lines[index].selection)
        )
    }

    /// Over the bubbles the canvas painted: the glyph is paint, this is the mouse's route to the
    /// thread it stands for, and the popover hangs on the same slot.
    private func commentTargets(_ gutter: CodeGutter) -> some View {
        let lineHeight = blockSize.height / CGFloat(gutter.rows.count)
        let advance = (blockSize.width - barWidth) / CGFloat(gutter.widthTemplate.count)
        let slotX = barWidth + CGFloat(gutter.symbolSlot.lowerBound) * advance
        return ZStack(alignment: .topLeading) {
            ForEach(Array(content.lines.enumerated()), id: \.element.id) { row in
                if row.element.commentCount > 0 {
                    Button { onComments(row.element.commentThreadID) } label: { Color.clear }
                        .buttonStyle(.plain)
                        // The review is the one focusable surface (see `ReviewView`): a target that
                        // could take the keyboard would answer `Space` with its own press.
                        .focusable(false)
                        .help("Show the comments")
                        .frame(width: CGFloat(gutter.symbolSlot.count) * advance, height: lineHeight)
                        .contentShape(.rect)
                        .offset(x: slotX, y: CGFloat(row.offset) * lineHeight)
                }
                if row.element.isCommentAnchor, let comments {
                    CommentPopover(
                        content: comments,
                        onBodyChange: onCommentBodyChange,
                        onSuggestionChange: onCommentSuggestionChange
                    )
                    .offset(x: slotX, y: (CGFloat(row.offset) + 0.5) * lineHeight)
                }
            }
        }
    }
}

/// So a step in another hunk does not rebuild this one's attributed text — the closures are the
/// pane's own and never change what is drawn.
extension HunkBodyView: Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.content == rhs.content && lhs.comments == rhs.comments
    }
}

#if DEBUG
#Preview("Every line state") {
    ThemedPreview { _ in HunkBodyStates() }
}

#Preview("Every line state · dark") {
    ThemedPreview(.dark) { _ in HunkBodyStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`). Three of
/// these lines are the only states no screen reference can reach: git's no-newline marker, whose
/// fixture sits in a file the review never opens on, a judged part's veiled lines, which only a
/// file re-opened to look again renders at all (ADR-009), and the line cursor. The last pair
/// differs by one space, which is the state the intra-line fill exists to make visible.
///
/// The lines run through the real two-stream lex and the real comparison rather than carrying
/// hand-written runs, so a tokenizer or a pairing this fixture disagrees with cannot pass its own
/// reference image.
struct HunkBodyStates: View {
    @Environment(\.theme) private var theme

    private static let lines: [DiffLine] = [
        .context(0, old: 11, new: 12, "@MainActor struct Greeting {"),
        .removal(1, old: 12, "    let name = \"old\"   // 1 of 2"),
        .addition(2, new: 13, "    let name = \"new\"   /* 2 of 2 */"),
        .noNewline(3),
        .removal(4, old: 13, "    let judged = Self.render(count: 3)"),
        .addition(5, new: 14, "    let judged = Self.render(count: 0x1F)"),
        .removal(6, old: 14, "  let spaced = 1"),
        .addition(7, new: 15, "    let spaced = 1")
    ]

    private static let hunk = DiffHunk(
        id: 0,
        oldStart: 11,
        oldCount: 4,
        newStart: 12,
        newCount: 4,
        heading: "",
        lines: lines
    )

    private static let tokens: [DiffLine.ID: [TokenRun]] = DiffSyntax.runs(of: hunk, language: .swift)

    private static let emphasis: [DiffLine.ID: [Range<Int>]] = DiffEmphasis.ranges(of: hunk)

    /// One part carrying every state at once: a context line, an intra-line pair, git's
    /// no-newline marker, a veiled pair, a published thread, an unsent one, a resolved one, and the
    /// line cursor.
    private static let part = HunkContent(
        filename: "a.txt",
        hunkID: 0,
        lineRange: hunk.header,
        mark: .unviewed,
        lines: lines.map { line in
            HunkContent.Line(
                filename: "a.txt",
                hunkID: 0,
                line: line,
                isViewed: line.id == 4 || line.id == 5,
                tokens: tokens[line.id] ?? [],
                emphasis: emphasis[line.id] ?? [],
                commentCount: [0, 2, 7].contains(line.id) ? 1 : 0,
                hasDraft: line.id == 2,
                commentsResolved: line.id == 7,
                selection: line.id == 6 ? .active : .unselected
            )
        }
    )

    var body: some View {
        HunkBodyView(content: Self.part)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.colors.paneBackground)
    }
}
#endif
