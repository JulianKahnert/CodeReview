import Models
import SwiftUI

/// The diff pane's jump bar: the file being reviewed, spelled the way Xcode's is — the change's
/// letter, the folders leading to it, and its own name carrying the focus emphasis (ADR-003).
/// The segments are display only; clicking the bar copies the whole path and reports what went
/// onto the pasteboard.
struct FileHeader: View {
    let content: FileHeaderContent
    let onCopy: (String) -> Void
    /// The chip's press, which the bar reports rather than interprets: it is the mouse's route to
    /// the comment layer `c` opens (ADR-008).
    var onComments: () -> Void = {}
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text(content.change.letter)
                .font(theme.fonts.codeEmphasized)
                .foregroundStyle(theme.colors.status(for: content.change))
            if let source = content.change.sourcePath {
                Text(source)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    .strikethrough()
                Image(systemName: "arrow.right")
                    .foregroundStyle(theme.colors.secondaryForeground)
            }
            // The click only says *that* the bar was clicked. What that means — the pasteboard and
            // the confirmation — is the reducer's, so none of it sits in a view body and all of it is
            // readable in a test.
            Button { onCopy(content.path) } label: { breadcrumb }
                .buttonStyle(.plain)
                // The review is the one focusable surface (see `ReviewView`); a button that could
                // take the keyboard would compete with it for every following key.
                .focusable(false)
                .help("Copy the path")
            // Space reserved and one step smaller than the bar's own font: appearing must not
            // shift the path, and a taller glyph would grow the bar.
            Image(systemName: "doc.on.doc")
                .font(theme.fonts.caption)
                .foregroundStyle(theme.colors.focus)
                .opacity(content.isPathCopied ? 1 : 0)
                .animation(.default, value: content.isPathCopied)
            Spacer(minLength: 0)
            if content.commentCount > 0 {
                CommentCount(
                    count: content.commentCount,
                    hasDraft: content.hasDraft,
                    isResolved: content.commentsResolved,
                    onOpen: onComments
                )
            }
        }
        .font(theme.fonts.label)
        .lineLimit(1)
        .truncationMode(.head)
    }

    private var breadcrumb: some View {
        HStack(spacing: 5) {
            // By position, not by name: a path repeats its own folder names often enough
            // (`Sources/CodeReviewKit/…/CodeReviewKit`) that the name is not an identity.
            ForEach(Array(content.folders.enumerated()), id: \.offset) { offset, folder in
                Text(folder)
                    .foregroundStyle(theme.colors.secondaryForeground)
                    // Rising with the position, so a band too narrow for the path spends its
                    // *head* — the segments are separate `Text`s and each truncates on its own.
                    .layoutPriority(Double(offset))
                Image(systemName: "chevron.compact.right")
                    .font(theme.fonts.caption)
                    .foregroundStyle(theme.colors.secondaryForeground)
            }
            Text(content.name)
                .font(theme.fonts.title(isFocused: content.isFocused))
                .foregroundStyle(theme.colors.title(isFocused: content.isFocused))
                // Above every folder: the file's own name is what identifies the row.
                .layoutPriority(Double(content.folders.count))
        }
    }
}

#if DEBUG
import ReviewAdapterDemo

#Preview("Modified · focused") {
    ThemedPreview { _ in JumpBarStates() }
}

#Preview("Modified · dark") {
    ThemedPreview(.dark) { _ in JumpBarStates() }
}

/// Rendered by the previews above and by the snapshot suite (see `ComponentCatalog`): the bar in
/// the states a live window can put it in — with and without the keyboard, over a rename, just
/// after a copy, and over a path too long for the band, which is what pins where it truncates.
struct JumpBarStates: View {
    var body: some View {
        VStack(spacing: 0) {
            bar(FileHeaderContent(file: DemoRepository.mixedChanges.changedFiles[1], isFocused: true))
            bar(FileHeaderContent(file: DemoRepository.mixedChanges.changedFiles[1], isFocused: false))
            bar(FileHeaderContent(file: DemoRepository.movedFiles.changedFiles[0], isFocused: true))
            bar(
                FileHeaderContent(
                    file: DemoRepository.mixedChanges.changedFiles[1],
                    isFocused: true,
                    isPathCopied: true
                )
            )
            if let deep = Self.deepestFile {
                bar(FileHeaderContent(file: deep, isFocused: true))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The fixture's longest path, so the last row is the one where the band runs out — and the
    /// file's own name is what has to survive it.
    private static var deepestFile: ChangedFile? {
        DemoRepository.addedDeletedAndBinary.changedFiles.max { $0.path.count < $1.path.count }
    }

    private func bar(_ content: FileHeaderContent) -> some View {
        HStack(spacing: 8) {
            FileHeader(content: content) { _ in }
            DiffContextControls(content: DiffContextSteps(context: .default)) { _ in }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.bar)
    }
}
#endif
