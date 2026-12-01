import Foundation

/// Follows lazygit's file view rather than a flat list of full paths.
public struct FileTree: Equatable, Sendable {
    public let nodes: [Node]

    public static let empty = FileTree(nodes: [])

    public init(nodes: [Node]) {
        self.nodes = nodes
    }

    /// Folder chains with a single child folder are merged into one row (`docs/api`
    /// rather than `docs` above `api`), so deep source trees do not push every file
    /// off the right edge. Files always keep their own row.
    public init(files: [ChangedFile]) {
        var root = FolderBuilder()
        for file in files {
            var components = file.path.split(separator: "/").map(String.init)
            guard !components.isEmpty else { continue }
            let name = components.removeLast()
            root.insert(file, named: name, under: components[...])
        }
        self.init(nodes: root.nodes(at: []))
    }

    public var rows: [Row] {
        var rows: [Row] = []
        func append(_ nodes: [Node], depth: Int) {
            for node in nodes {
                switch node.kind {
                case let .folder(children):
                    rows.append(Row(id: node.id, depth: depth, name: node.name, file: nil))
                    append(children, depth: depth + 1)

                case let .file(file):
                    rows.append(Row(id: node.id, depth: depth, name: node.name, file: file))
                }
            }
        }
        append(nodes, depth: 0)
        return rows
    }

    public struct Node: Identifiable, Equatable, Sendable {
        /// Repository-relative path of this node, with a trailing `/` on folders —
        /// unique across the whole tree. The slash is what keeps it unique: when a
        /// file is replaced by a folder of the same name, git reports both halves
        /// (`config` deleted, `config/app.yml` added), and a bare path would give the
        /// folder node and the deleted file's node the same id.
        public let id: String
        /// What the row shows. A collapsed folder chain shows `docs/api`.
        public let name: String
        public let kind: Kind

        public init(id: String, name: String, kind: Kind) {
            self.id = id
            self.name = name
            self.kind = kind
        }
    }

    public enum Kind: Equatable, Sendable {
        case folder([Node])
        case file(ChangedFile)
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public let id: String
        public let depth: Int
        public let name: String
        /// `nil` on a folder row.
        public let file: ChangedFile?

        public init(id: String, depth: Int, name: String, file: ChangedFile?) {
            self.id = id
            self.depth = depth
            self.name = name
            self.file = file
        }
    }
}

/// Kept separate from `FileTree` so the public tree stays an immutable value with no
/// half-built states.
private struct FolderBuilder {
    private var subfolders: [String: FolderBuilder] = [:]
    private var files: [ChangedFile] = []

    mutating func insert(_ file: ChangedFile, named name: String, under folders: ArraySlice<String>) {
        guard let next = folders.first else {
            files.append(file)
            return
        }
        var subfolder = subfolders[next] ?? FolderBuilder()
        subfolder.insert(file, named: name, under: folders.dropFirst())
        subfolders[next] = subfolder
    }

    /// Folders before files, each group sorted case-insensitively — the ordering
    /// lazygit uses. The comparison is deliberately locale-independent so the order
    /// cannot shift between machines and break a snapshot test.
    func nodes(at path: [String]) -> [FileTree.Node] {
        let folderNodes = subfolders.keys
            .sorted(by: FolderBuilder.precedes)
            .compactMap { name in subfolders[name]?.collapsedNode(named: name, at: path) }
        let fileNodes = files
            .sorted { FolderBuilder.precedes($0.name, $1.name) }
            .map { FileTree.Node(id: $0.path, name: $0.name, kind: .file($0)) }
        return folderNodes + fileNodes
    }

    private func collapsedNode(named name: String, at path: [String]) -> FileTree.Node {
        let ownPath = path + [name]
        if files.isEmpty, subfolders.count == 1,
           let onlyChild = subfolders.keys.first, let subfolder = subfolders[onlyChild] {
            let collapsed = subfolder.collapsedNode(named: onlyChild, at: ownPath)
            return FileTree.Node(id: collapsed.id, name: "\(name)/\(collapsed.name)", kind: collapsed.kind)
        }
        // The trailing slash makes folder ids structurally disjoint from file ids: a
        // file node's id is a blob path, and a blob path never ends in `/`.
        return FileTree.Node(
            id: ownPath.joined(separator: "/") + "/",
            name: name,
            kind: .folder(nodes(at: ownPath))
        )
    }

    /// Case-insensitive, with the raw value as a tiebreak so the order is total —
    /// `Recipe.swift` and `recipe.swift` can coexist and must not compare equal.
    private static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        switch lhs.compare(rhs, options: .caseInsensitive) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs < rhs
        }
    }
}
