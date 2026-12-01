import ComposableArchitecture
import SwiftUI
import TipKit

struct FileTreeView: View {
    @Bindable var store: StoreOf<FileTreeFeature>
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(store.fileContents) { content in
                            row(content)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                    // The selected row is a rounded fill inside the column rather than a band across
                    // it, which is what a source list looks like — so the rows are inset from both
                    // edges by the radius they are rounded with.
                    .padding(.horizontal, 8)
                }
                // The tree outgrows the pane, so the selection brings itself into view. No
                // anchor: SwiftUI then scrolls the shortest distance instead of re-centring.
                .onChange(of: store.selectedFileID) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ content: FileContent) -> some View {
        switch content.kind {
        case let .folder(folder):
            // Reserved on folder rows too, so names at the same depth line up.
            HStack(spacing: 0) {
                CursorBar(selection: content.selection, isFlush: true)
                FolderRow(content: folder)
                    .modifier(SidebarRowInsets(depth: folder.depth))
            }
            .frame(minHeight: theme.metrics.sidebarRowHeight)

        case let .file(file):
            Button {
                store.send(.fileSelected(file.id))
            } label: {
                HStack(spacing: 0) {
                    CursorBar(selection: content.selection, isFlush: true)
                    FileRow(content: file)
                        .modifier(SidebarRowInsets(depth: file.depth))
                }
                .frame(minHeight: theme.metrics.sidebarRowHeight)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // The review is the one focusable surface (see `ReviewView`): a row that could take
            // the keyboard would answer `Space` by selecting itself, behind whatever layer is up.
            .focusable(false)
            // No `isPresented` binding and no `.focusable`: the tip must not re-introduce a focus
            // claim on a row this app deliberately keeps out of the responder chain.
            .popoverTip(fileModeTip(for: content.tourStep), arrowEdge: .trailing)
            // Clipped to the fill's own shape, so the cursor bar's square corners follow the
            // rounded selection instead of standing out over it.
            .clipShape(.rect(cornerRadius: theme.metrics.selectionCornerRadius))
            .background(
                theme.colors.selection(for: content.selection),
                in: .rect(cornerRadius: theme.metrics.selectionCornerRadius)
            )
        }
    }

    private func fileModeTip(for step: TourStep?) -> FileModeTip? {
        switch step {
        case .fileMode:
            return FileModeTip()

        case .openRepository, .welcome, .hunkMode, .lineMode, .pullRequestInfo, nil:
            return nil
        }
    }
}

#if DEBUG
#Preview("Nested folders · focused") {
    ThemedPreview { theme in
        FileTreeView(store: Store(initialState: .loaded(.nestedFolders)) { FileTreeFeature() })
            .frame(width: theme.metrics.sidebarWidth, height: 420)
    }
}

#Preview("Nested folders · unfocused") {
    ThemedPreview { theme in
        FileTreeView(store: Store(initialState: .loaded(.nestedFolders, isFocused: false)) { FileTreeFeature() })
            .frame(width: theme.metrics.sidebarWidth, height: 420)
    }
}

#Preview("Moved files") {
    ThemedPreview { theme in
        FileTreeView(store: Store(initialState: .loaded(.movedFiles)) { FileTreeFeature() })
            .frame(width: theme.metrics.sidebarWidth, height: 420)
    }
}

#Preview("One file viewed") {
    ThemedPreview { theme in
        FileTreeView(store: Store(initialState: .loaded(.mixedChanges, marks: .midReview)) { FileTreeFeature() })
            .frame(width: theme.metrics.sidebarWidth, height: 420)
    }
}

#Preview("Searching") {
    ThemedPreview { theme in
        FileTreeView(store: Store(initialState: .loaded(.nestedFolders, searching: "File")) { FileTreeFeature() })
            .frame(width: theme.metrics.sidebarWidth, height: 420)
    }
}

#Preview("Searching · no matches") {
    ThemedPreview { theme in
        FileTreeView(store: Store(initialState: .loaded(.nestedFolders, searching: "zzz")) { FileTreeFeature() })
            .frame(width: theme.metrics.sidebarWidth, height: 420)
    }
}
#endif
