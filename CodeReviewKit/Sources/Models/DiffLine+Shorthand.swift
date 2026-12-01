/// Demo fixtures and component previews are read far more often than they are written, so their
/// lines are built through these rather than through `DiffLine`'s full initialiser. `package`
/// rather than `public`: both `ReviewAdapterDemo` and `ReviewUI` hand-build fixtures, nothing
/// outside the package does.
extension DiffLine {
    package static func context(_ id: Int, old: Int, new: Int, _ text: String) -> Self {
        Self(id: id, kind: .context, oldNumber: old, newNumber: new, text: text)
    }

    package static func addition(_ id: Int, new: Int, _ text: String) -> Self {
        Self(id: id, kind: .addition, oldNumber: nil, newNumber: new, text: text)
    }

    package static func removal(_ id: Int, old: Int, _ text: String) -> Self {
        Self(id: id, kind: .removal, oldNumber: old, newNumber: nil, text: text)
    }

    package static func noNewline(_ id: Int) -> Self {
        Self(id: id, kind: .noNewline, oldNumber: nil, newNumber: nil, text: " No newline at end of file")
    }
}
