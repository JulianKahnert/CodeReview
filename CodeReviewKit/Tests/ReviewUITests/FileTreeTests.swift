import Models
import ReviewAdapterDemo
import Testing

@testable import ReviewUI

@Suite("File tree")
struct FileTreeTests {
    @Test("Folders come before files, each sorted case-insensitively")
    func ordering() {
        let tree = FileTree(files: [
            .stub("zebra.md"),
            .stub("Apple.md"),
            .stub("src/main.swift"),
            .stub("Docs/guide.md")
        ])

        #expect(tree.rows.map(\.name) == ["Docs", "guide.md", "src", "main.swift", "Apple.md", "zebra.md"])
    }

    @Test("Nesting is expressed as depth, one level per folder")
    func depths() {
        let tree = FileTree(files: [
            .stub("README.md"),
            .stub("docs/guide.md"),
            .stub("docs/api/spec.md"),
            .stub("docs/api/examples.md")
        ])

        let rows = tree.rows
        #expect(rows.map(\.name) == ["docs", "api", "examples.md", "spec.md", "guide.md", "README.md"])
        #expect(rows.map(\.depth) == [0, 1, 2, 2, 1, 0])
    }

    @Test("A chain of single-child folders collapses into one row")
    func collapsesSingleChildChain() {
        let tree = FileTree(files: [.stub("Sources/CodeReviewKit/Models/FileTree.swift")])

        let rows = tree.rows
        #expect(rows.map(\.name) == ["Sources/CodeReviewKit/Models", "FileTree.swift"])
        #expect(rows.map(\.depth) == [0, 1])
    }

    @Test("A folder that also holds a file does not collapse into its child")
    func doesNotCollapsePastAFile() {
        let tree = FileTree(files: [
            .stub("docs/index.md"),
            .stub("docs/api/spec.md")
        ])

        #expect(tree.rows.map(\.name) == ["docs", "api", "spec.md", "index.md"])
    }

    @Test("Branching stops the collapse at the branch point")
    func stopsCollapsingAtABranch() {
        let tree = FileTree(files: [
            .stub("a/b/c/one.txt"),
            .stub("a/b/d/two.txt")
        ])

        let rows = tree.rows
        #expect(rows.map(\.name) == ["a/b", "c", "one.txt", "d", "two.txt"])
        #expect(rows.map(\.depth) == [0, 1, 2, 1, 2])
    }

    @Test("Every row's id is the node's path, slash-terminated for folders, so ids stay unique")
    func rowIdentity() {
        let tree = FileTree(files: [
            .stub("docs/api/spec.md"),
            .stub("src/api/spec.md")
        ])

        let ids = tree.rows.map(\.id)
        #expect(ids == ["docs/api/", "docs/api/spec.md", "src/api/", "src/api/spec.md"])
        #expect(Set(ids).count == ids.count)
    }

    @Test("Only changed files appear — a tree of nothing is empty")
    func emptyTree() {
        #expect(FileTree(files: []).rows.isEmpty)
        #expect(FileTree.empty.rows.isEmpty)
    }

    @Test("Every file row carries its change, so the pane can show the status letter")
    func rowsCarryTheirFile() throws {
        let tree = FileTree(files: [.stub("docs/notes.md", change: .deleted)])

        let fileRow = try #require(tree.rows.first { $0.file != nil })
        #expect(fileRow.file?.change == .deleted)
        #expect(fileRow.file?.change.letter == "D")
    }

    @Test("A tree built from no files is the empty tree, not a tree of empty folders")
    func buildingFromNothingIsTheEmptyTree() {
        #expect(FileTree(files: []) == .empty)
        #expect(FileTree(files: []).nodes.isEmpty)
    }

    @Test("A single file at the repository root is one row at depth zero")
    func singleFileAtTheRoot() throws {
        let tree = FileTree(files: [.stub("README.md")])

        #expect(tree.rows.count == 1)
        let row = try #require(tree.rows.first)
        #expect(row.depth == 0)
        #expect(row.name == "README.md")
        #expect(row.id == "README.md")
        #expect(row.file?.path == "README.md")
    }

    @Test("A chain of five single-child folders still collapses into one row")
    func collapsesAChainOfFive() {
        let tree = FileTree(files: [.stub("a/b/c/d/e/deep.txt")])

        let rows = tree.rows
        #expect(rows.map(\.name) == ["a/b/c/d/e", "deep.txt"])
        #expect(rows.map(\.depth) == [0, 1])
        #expect(rows.map(\.id) == ["a/b/c/d/e/", "a/b/c/d/e/deep.txt"])
    }

    @Test("The collapse runs up to the folder that holds the files, not past it")
    func collapseStopsAtTheFolderHoldingTheFiles() {
        let tree = FileTree(files: [
            .stub("a/b/c/one.txt"),
            .stub("a/b/c/two.txt")
        ])

        let rows = tree.rows
        #expect(rows.map(\.name) == ["a/b/c", "one.txt", "two.txt"])
        #expect(rows.map(\.depth) == [0, 1, 1])
        #expect(rows.map(\.id) == ["a/b/c/", "a/b/c/one.txt", "a/b/c/two.txt"])
    }

    @Test("A folder holding one single file never collapses into that file")
    func collapseNeverSwallowsTheFile() {
        #expect(FileTree(files: [.stub("assets/logo.svg")]).rows.map(\.name) == ["assets", "logo.svg"])
        #expect(FileTree(files: [.stub("a/b/c/only.txt")]).rows.map(\.name) == ["a/b/c", "only.txt"])
    }

    @Test("Two files whose names differ only in case both keep a row, in a stable order")
    func namesDifferingOnlyInCase() {
        let tree = FileTree(files: [.stub("recipe.swift"), .stub("Recipe.swift")])

        #expect(tree.rows.map(\.name) == ["Recipe.swift", "recipe.swift"])
    }

    @Test("Folders whose names differ only in case stay two folders")
    func foldersDifferingOnlyInCase() {
        let tree = FileTree(files: [.stub("docs/b.md"), .stub("Docs/a.md")])

        let rows = tree.rows
        #expect(rows.map(\.name) == ["Docs", "a.md", "docs", "b.md"])
        #expect(rows.map(\.depth) == [0, 1, 0, 1])
    }

    @Test("The same file name in two folders keeps each row's own file")
    func sameNameInTwoFolders() throws {
        let tree = FileTree(files: [
            .stub("docs/api/spec.md", change: .added),
            .stub("src/api/spec.md", change: .deleted)
        ])

        let fileRows = tree.rows.filter { $0.file != nil }
        #expect(fileRows.map(\.name) == ["spec.md", "spec.md"])
        #expect(fileRows.compactMap { $0.file?.change } == [.added, .deleted])
    }

    @Test("Spaces, dots and non-ASCII characters survive in folder and file names")
    func awkwardNames() {
        let tree = FileTree(files: [
            .stub("Preview Content/v1.2.3/notes für alle.md"),
            .stub(".github/workflows/ci.yml")
        ])

        let rows = tree.rows
        #expect(rows.map(\.name) == [
            ".github/workflows", "ci.yml", "Preview Content/v1.2.3", "notes für alle.md"
        ])
        #expect(rows.map(\.depth) == [0, 1, 0, 1])
        #expect(rows.map(\.id).last == "Preview Content/v1.2.3/notes für alle.md")
    }

    @Test("Sorting is locale-independent, so non-ASCII names land after the ASCII ones")
    func localeIndependentOrder() {
        // Deliberate: a locale-aware collation would order these differently on a German
        // machine than on a US one and the committed snapshots would stop matching.
        let tree = FileTree(files: [
            .stub("über.md"),
            .stub("apple.md"),
            .stub("Zebra.md"),
            .stub("_hidden.md")
        ])

        #expect(tree.rows.map(\.name) == ["_hidden.md", "apple.md", "Zebra.md", "über.md"])
    }

    @Test("Folder names that are canonically equivalent are one folder")
    func canonicallyEquivalentFolderNames() {
        // macOS hands out decomposed names while git may report the composed form;
        // Swift compares them equal, so both files land in the same folder rather than
        // in two rows that look identical.
        let tree = FileTree(files: [
            .stub("café/a.md"),
            .stub("cafe\u{0301}/b.md")
        ])

        #expect(tree.rows.map(\.name) == ["café", "a.md", "b.md"])
    }

    @Test("A file with no path components is skipped rather than becoming a nameless row")
    func pathsWithoutComponentsAreSkipped() {
        let tree = FileTree(files: [.stub(""), .stub("/"), .stub("kept.md")])

        #expect(tree.rows.map(\.name) == ["kept.md"])
    }

    @Test("A moved file sits at its new path and carries where it came from")
    func renamedFileSitsAtItsNewPath() throws {
        let tree = FileTree(files: DemoRepository.movedFiles.changedFiles)

        let rows = tree.rows
        #expect(rows.map(\.name) == [
            "docs/decisions",
            "0001-repository-client.md",
            "Sources/CodeReviewKit/Clients",
            "RepositoryClient+Demo.swift",
            "RepositoryClient.swift"
        ])
        let moved = try #require(rows.first { $0.name == "0001-repository-client.md" })
        #expect(moved.id == "docs/decisions/0001-repository-client.md")
        #expect(moved.file?.change == .renamed(from: "notes/repository-client.md"))
        // The old location is not a row of its own — a rename is one entry, as on GitHub.
        #expect(rows.contains(where: { $0.name.hasPrefix("notes") }) == false)
    }

    @Test("A deep fixture flattens to exactly the rows and depths the pane renders")
    func nestedFixtureFlattening() {
        let rows = FileTree(files: DemoRepository.nestedFolders.changedFiles).rows

        #expect(rows.map(\.name) == [
            "Sources/CodeReviewKit",
            "Features/Review",
            "ReviewFeature.swift",
            "Models",
            "FileTree.swift",
            "Tests/CodeReviewKitTests",
            "FileTreeTests.swift",
            "Package.swift"
        ])
        #expect(rows.map(\.depth) == [0, 1, 2, 1, 2, 0, 1, 0])
    }

    @Test("Every changed file appears on exactly one row", arguments: DemoRepository.allCases)
    func everyFileAppearsExactlyOnce(repository: DemoRepository) {
        let files = repository.changedFiles
        let rows = FileTree(files: files).rows

        let fileRows = rows.filter { $0.file != nil }
        #expect(fileRows.compactMap { $0.file?.path }.sorted() == files.map(\.path).sorted())
        #expect(rows.allSatisfy { !$0.name.isEmpty })
        #expect(rows.allSatisfy { $0.depth >= 0 })
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test("The tree does not depend on the order the files arrive in")
    func buildingIsIdempotentAndOrderIndependent() {
        let files = DemoRepository.nestedFolders.changedFiles + DemoRepository.movedFiles.changedFiles

        // The builder walks a dictionary, so the sort is the only thing keeping the
        // output stable — build it twice and from two orders to hold that down.
        let tree = FileTree(files: files)
        let again = FileTree(files: files)
        #expect(tree == again)
        #expect(tree == FileTree(files: files.reversed()))
        #expect(tree.rows == FileTree(files: files.shuffled()).rows)
    }

    @Test("A file replaced by a folder of the same name still yields unique row ids")
    func fileAndFolderOfTheSameName() {
        // git reports both halves when a file becomes a directory: `config` deleted and
        // `config/app.yml` added. `Node.id` is documented as unique across the tree and
        // the pane's `ForEach` depends on it.
        let tree = FileTree(files: [
            .stub("config", change: .deleted),
            .stub("config/app.yml", change: .added)
        ])

        let ids = tree.rows.map(\.id)
        #expect(ids == ["config/", "config/app.yml", "config"])
        #expect(Set(ids).count == ids.count)
    }
}

extension ChangedFile {
    /// Path-only file for tree tests — the tree never looks at the diff.
    static func stub(_ path: String, change: FileChange = .modified) -> Self {
        Self(path: path, change: change, diff: .text([]))
    }
}
