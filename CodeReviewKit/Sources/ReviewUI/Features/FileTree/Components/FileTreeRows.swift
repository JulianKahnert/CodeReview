import Models
import SwiftUI

struct FolderRow: View {
    let content: FileContent.Folder
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "folder")
                .foregroundStyle(theme.colors.secondaryForeground)
            Text(content.name)
                .foregroundStyle(theme.colors.secondaryForeground)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
        }
        .font(theme.fonts.label)
    }
}

struct FileRow: View {
    let content: FileContent.File
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            // Faded together, so a viewed file reads as one settled row rather than as a name
            // that lost its status letter.
            HStack(spacing: 6) {
                Text(content.change.letter)
                    .font(theme.fonts.codeEmphasized)
                    .foregroundStyle(theme.colors.status(for: content.change))
                    .frame(width: 12, alignment: .leading)

                VStack(alignment: .leading, spacing: 0) {
                    Text(content.name)
                        .foregroundStyle(theme.colors.codeForeground)
                    if let source = content.change.sourcePath {
                        Text(source)
                            .font(theme.fonts.caption)
                            .foregroundStyle(theme.colors.secondaryForeground)
                            .strikethrough()
                            .truncationMode(.head)
                    }
                }
                .lineLimit(1)
            }
            .opacity(theme.metrics.dimming(isViewed: content.mark == .viewed))
            Spacer(minLength: 0)
            // How a reviewer finds out a file has comments at all: `c` carries no chip on the bar,
            // deliberately (ADR-008), so this row and the gutter markers are the way in.
            if content.commentCount > 0 {
                CommentCount(count: content.commentCount, hasDraft: content.hasDraft, isResolved: content.commentsResolved)
            }
            ViewedCheckbox(state: content.mark)
        }
        .font(theme.fonts.label)
    }
}

/// The insets a sidebar row is given by whatever lays it out, indent included: the rows render
/// content and carry no size of their own.
struct SidebarRowInsets: ViewModifier {
    let depth: Int
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(.leading, 8 + CGFloat(depth) * theme.metrics.indentPerLevel)
            .padding(.trailing, 8)
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("File rows") {
    ThemedPreview { _ in FileRowStates() }
}

#Preview("File rows · dark") {
    ThemedPreview(.dark) { _ in FileRowStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`): the states
/// the file tree can be in, including the hunkless file whose viewed state has to be stored rather
/// than derived (ADR-009).
struct FileRowStates: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            FolderRow(content: FileContent.Folder(name: "Sources/CodeReviewKit", depth: 0))
                .modifier(SidebarRowInsets(depth: 0))
                .frame(minHeight: theme.metrics.sidebarRowHeight)
            row(0, of: .mixedChanges, mark: .unviewed)
            row(1, of: .mixedChanges, mark: .viewed)
            // In progress is a mark count, not a property of a file, so any changed file can
            // stand for it.
            row(2, of: .nestedFolders, mark: .partiallyViewed)
            row(0, of: .movedFiles, mark: .unviewed)
            row(0, of: .addedDeletedAndBinary, mark: .viewed)
            row(2, of: .addedDeletedAndBinary, mark: .unviewed)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.colors.sidebarBackground)
    }

    /// Reached through `dropFirst`, never by subscript: a fixture that loses a file has to cost
    /// this catalogue a row the reference then misses, not take the whole test process down.
    @ViewBuilder
    private func row(_ index: Int, of repository: DemoRepository, mark: MarkState) -> some View {
        if let file = repository.changedFiles.dropFirst(index).first {
            FileRow(content: FileContent.File(file: file, depth: 1, mark: mark))
                .modifier(SidebarRowInsets(depth: 1))
                .frame(minHeight: theme.metrics.sidebarRowHeight)
        }
    }
}
#endif
