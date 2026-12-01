import Dependencies
import Foundation
import Git2
import Models

extension ExampleRepository: DependencyKey {
    /// Always the same folder: a second click is meant to find the first one's result gone,
    /// not to pile up a new one beside it.
    public static let liveValue = Self(
        create: {
            let url = FileManager.default.temporaryDirectory
                .appending(path: "example-repository", directoryHint: .isDirectory)
            try await LibGit2.createExampleRepo(at: url)
            return url
        }
    )
}

extension LibGit2 {
    /// Rebuilds the example repository at `url` from scratch, commits the first tree, then
    /// replaces the working tree with the second — nothing here is ever staged.
    @concurrent
    static func createExampleRepo(at url: URL) async throws {
        let manager = FileManager.default
        if manager.folderExists(at: url) {
            try manager.removeItem(at: url)
        }
        try manager.copyItem(at: try exampleResource(named: "committed"), to: url)

        let repository = try Git2Repository.initialize(at: url, initialBranch: "main")
        let index = try repository.index()
        for path in try relativeFilePaths(under: url) {
            try index.addFromWorkingTree(path)
        }
        try index.write()
        let tree = try index.writeTree()
        _ = try repository.commit(
            tree: tree,
            message: "Model the ordering context\n",
            author: Git2Signature(name: "CodeReview", email: "example@codereview.invalid"),
            at: Date(timeIntervalSince1970: 1_767_258_000)
        )

        for entry in try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        where entry.lastPathComponent != ".git" {
            try manager.removeItem(at: entry)
        }
        let working = try exampleResource(named: "working")
        for entry in try manager.contentsOfDirectory(at: working, includingPropertiesForKeys: nil)
        where !entry.lastPathComponent.hasPrefix(".") {
            try manager.copyItem(at: entry, to: url.appending(path: entry.lastPathComponent))
        }
    }

    /// `Bundle.module` resolves differently under `swift test` and inside the app bundle, so the
    /// path is always asked for rather than assumed.
    private static func exampleResource(named name: String) throws -> URL {
        guard let base = Bundle.module.url(forResource: "ExampleRepository", withExtension: nil) else {
            throw ReviewError.bundleResourceMissing(name: "ExampleRepository")
        }
        return base.appending(path: name, directoryHint: .isDirectory)
    }

    /// `subpathsOfDirectory`: `/var` is a symlink the URL enumerator resolves. Excludes `.git`
    /// and any dotfile — a stray `.DS_Store` would otherwise join the tree and move its id.
    static func relativeFilePaths(under root: URL) throws -> [String] {
        let manager = FileManager.default
        let rootPath = root.path(percentEncoded: false)
        return try manager.subpathsOfDirectory(atPath: rootPath)
            .filter { relative in !relative.split(separator: "/").contains { $0.hasPrefix(".") } }
            .filter { relative in
                var isDirectory: ObjCBool = false
                manager.fileExists(atPath: rootPath + "/" + relative, isDirectory: &isDirectory)
                return !isDirectory.boolValue
            }
            .sorted()
    }
}
