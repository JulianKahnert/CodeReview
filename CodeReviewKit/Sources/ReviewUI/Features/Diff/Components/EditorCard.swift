import SwiftUI

/// The card over the review holding the whole file (ADR-010): the path and the hunk it opened at
/// in a `.bar` band, then the file's own line numbers beside the source.
struct EditorCard: View {
    let content: EditorCardContent
    let size: CGSize
    let onBufferChange: (String) -> Void
    let onEscape: () -> Void
    let onSave: () -> Void
    @Environment(\.theme) private var theme
    /// The gutter's own width once its numbers are measured — `theme` is not available before the
    /// first layout, so the read site falls back to the metric it would otherwise have used.
    @State private var gutterWidth: CGFloat?
    /// The editor's own rendered height, `HunkEditor`'s `.padding(.vertical, 4)` included.
    @State private var editorHeight: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                PathBreadcrumb(folders: content.folders, name: content.name, isFocused: true)
                if let hunkHeader = content.hunkHeader {
                    Text(hunkHeader)
                        .font(theme.fonts.code)
                        .foregroundStyle(theme.colors.secondaryForeground)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            Divider()
            source
        }
        // The per-session identity SwiftUI needs to build a fresh text view for a second session
        // — the whole point of the serial (ADR-010) — and what `HunkEditorFocusProofUITests` measures.
        .id(content.serial)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(theme.colors.paneBackground)
        .clipShape(.rect(cornerRadius: 12))
        .shadow(radius: 20, y: 6)
    }

    private var source: some View {
        ZStack(alignment: .topLeading) {
            ScrollViewReader { scroller in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        gutter
                        HunkEditor(
                            source: content.buffer,
                            caretOffset: content.initialCaretOffset,
                            sourceTokens: content.tokens,
                            onBufferChange: onBufferChange,
                            onEscape: onEscape,
                            onSave: onSave
                        )
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { editorHeight = $0 }
                    }
                }
                .onAppear { scroller.scrollTo(content.anchorLine, anchor: .center) }
            }
            // Xcode's rule, standing the full height of the source area rather than scrolling
            // with the numbers.
            Rectangle()
                .fill(theme.colors.gutterForeground.opacity(0.3))
                .frame(width: 1)
                .offset(x: gutterWidth ?? (theme.metrics.lineNumberWidth + theme.metrics.lineNumberPadding))
        }
    }

    private var gutter: some View {
        VStack(alignment: .trailing, spacing: 0) {
            ForEach(1...lineCount, id: \.self) { number in
                Text(String(number))
                    .font(theme.fonts.code)
                    .foregroundStyle(theme.colors.gutterForeground)
                    .frame(height: lineHeight)
                    .id(number)
            }
        }
        .frame(minWidth: theme.metrics.lineNumberWidth, alignment: .trailing)
        .padding(.trailing, theme.metrics.lineNumberPadding)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gutterWidth = $0 }
        // The editor's own text container inset, so number and line share a baseline.
        .padding(.top, 1)
    }

    private var lineCount: Int {
        max(content.buffer.components(separatedBy: "\n").count, 1)
    }

    /// A `Text` row's own line height and `TextEditor`'s `NSLayoutManager` pitch drift apart at
    /// larger point sizes, so each number row is sized to the editor's own measured pitch instead
    /// — `nil` until the first layout, the same as `gutterWidth`.
    private var lineHeight: CGFloat? {
        guard let editorHeight else { return nil }
        let verticalPadding: CGFloat = 8   // HunkEditor's own .padding(.vertical, 4), top and bottom
        return (editorHeight - verticalPadding) / CGFloat(lineCount)
    }
}

#if DEBUG
import Models
import ReviewAdapterDemo

#Preview("States") {
    ThemedPreview { _ in EditorCardStates() }
}

#Preview("States · dark") {
    ThemedPreview(.dark) { _ in EditorCardStates() }
}

/// Rendered by the preview above and by the snapshot suite (see `ComponentCatalog`): a
/// hunk-anchored session, a file-anchored one — which has no hunk header — and a refused commit,
/// whose banner sits beside the card rather than inside it (ADR-010).
struct EditorCardStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            hunkAnchoredState()
            fileAnchoredState()
            refusedCommitState()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(16)
        .background(theme.colors.sidebarBackground)
    }

    @ViewBuilder
    private func hunkAnchoredState() -> some View {
        if let card = card(.swiftSource, hunkID: 0) {
            EditorCard(content: card, size: Self.cardSize, onBufferChange: { _ in }, onEscape: {}, onSave: {})
        }
    }

    @ViewBuilder
    private func fileAnchoredState() -> some View {
        if let card = fileAnchoredCard() {
            EditorCard(content: card, size: Self.cardSize, onBufferChange: { _ in }, onEscape: {}, onSave: {})
        }
    }

    private func fileAnchoredCard() -> EditorCardContent? {
        var review = ReviewFeature.State.loaded(.mixedChanges, focus: .fileList)
        guard let content = review.diff.selectedFile.flatMap({ DemoRepository.mixedChanges.content(for: $0.path) })
        else { return nil }
        review.diff.editor.enterFileInsert(todo: false, content: content)
        return review.diff.editorCard
    }

    private func refusedCommitState() -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let card = card(.swiftSource, hunkID: 0) {
                EditorCard(content: card, size: Self.cardSize, onBufferChange: { _ in }, onEscape: {}, onSave: {})
            }
            EditFailureBanner(content: EditFailureContent(
                detail: "‘Sources/CodeReviewKit/Models/Greeting.swift’ changed while it was being edited.",
                rejectedBuffer: "public let count = 0x1F"
            ))
            .frame(width: Self.cardSize.width)
        }
    }

    private func card(_ repository: DemoRepository, hunkID: Int) -> EditorCardContent? {
        var review = ReviewFeature.State.loaded(repository, focus: .diff)
        guard let content = review.diff.selectedFile.flatMap({ repository.content(for: $0.path) }) else { return nil }
        review.diff.editor.enterInsert(todo: false, hunkID: hunkID, at: nil, content: content)
        return review.diff.editorCard
    }

    private static let cardSize = CGSize(width: 560, height: 320)
}
#endif
