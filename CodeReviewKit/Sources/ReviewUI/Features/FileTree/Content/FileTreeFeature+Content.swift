import Models

/// What the file pane renders, answered here rather than in a view body.
extension FileTreeFeature.State {
    /// The file's own wait outranks a value — a mark that has not answered claims neither
    /// (ADR-009) — and completeness outranks progress, because a fully viewed file is never also
    /// in progress.
    private func mark(of file: ChangedFile) -> MarkState {
        if MarkTarget.isInFlight(marksInFlight, forFile: file.id) { return .pending }
        if viewedFileIDs.contains(file.id) { return .viewed }
        return partiallyViewedFileIDs.contains(file.id) ? .partiallyViewed : .unviewed
    }

    public var fileContents: [FileContent] {
        rows.map { row in
            let kind: FileContent.Kind = if let file = row.file {
                .file(FileContent.File(
                    file: file,
                    depth: row.depth,
                    mark: mark(of: file),
                    commentCount: commentCounts[file.id]?.count ?? 0,
                    hasDraft: commentCounts[file.id]?.hasDraft ?? false,
                    commentsResolved: commentCounts[file.id]?.isResolved ?? false
                ))
            } else {
                .folder(FileContent.Folder(name: row.name, depth: row.depth))
            }
            return FileContent(
                id: row.id,
                selection: selection(ofFile: row.file?.id),
                kind: kind,
                tourStep: tourStep(ofFile: row.file?.id)
            )
        }
    }

    private func selection(ofFile id: ChangedFile.ID?) -> SelectionState {
        guard let id, id == selectedFileID else { return .unselected }
        return isFocused ? .active : .inactive
    }

    /// `nil` on every folder row and every file row but the selected one — the tour's own anchor
    /// is already narrowed to `.fileMode` or `nil` by the parent (`ReviewFeature.State.syncTourAnchor`).
    private func tourStep(ofFile id: ChangedFile.ID?) -> TourStep? {
        guard let id, id == selectedFileID else { return nil }
        return tourStep
    }
}
