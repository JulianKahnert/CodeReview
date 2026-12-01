import Foundation
import Testing
import TestSupport

/// One working tree to read, and the folder to open it at — which is not always the repository
/// root: a linked worktree and a subdirectory are both shapes the discovery has to answer for.
///
/// The fixtures are grouped by what they are *for*, and the groups are separate properties rather
/// than one literal because a single array of this size is more than the type checker will take.
struct WorkingTreeFixture: Sendable, CustomTestStringConvertible {
    let name: String
    let build: @Sendable (TemporaryRepository) throws -> URL

    var testDescription: String { name }

    init(_ name: String, _ build: @escaping @Sendable (TemporaryRepository) throws -> URL) {
        self.name = name
        self.build = build
    }

    static let all: [Self] = shapes + moves + specialFiles + marks + discovery

    // MARK: - The ordinary shapes of a change

    private static let shapes: [Self] = [
        .init("a clean working tree") { repository in
            repository.root
        },

        .init("a modification at the root and one nested deep") { repository in
            try repository.commit([
                "README.md": (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n",
                "Sources/App/Deeply/Nested/Feature.swift": "struct Feature {\n    let value = 1\n}\n"
            ])
            var lines = (1...30).map { "line \($0)" }
            lines[4] = "line 5 changed"
            lines[24] = "line 25 changed"
            try repository.write(lines.joined(separator: "\n") + "\n", to: "README.md")
            try repository.write(
                "struct Feature {\n    // a note\n    let value = 2\n}\n",
                to: "Sources/App/Deeply/Nested/Feature.swift"
            )
            return repository.root
        },

        .init("a deletion, an addition and a modification together") { repository in
            try repository.commit([
                "gone.txt": "content\n",
                "kept.txt": "one\ntwo\nthree\n",
                "staged-gone.txt": "content\n"
            ])
            try FileManager.default.removeItem(at: repository.root.appending(path: "gone.txt"))
            try repository.git(["rm", "staged-gone.txt"])
            try repository.write("one\nTWO\nthree\n", to: "kept.txt")
            try repository.write("brand new\n", to: "added.txt")
            try repository.git(["add", "added.txt"])
            return repository.root
        },

        .init("a wholly untracked directory beside an ignored one") { repository in
            try repository.commit(["README.md": "# Title\n", ".gitignore": "build/\n"])
            try repository.write("noise\n", to: "build/artifact.txt")
            try repository.write("one\n", to: "fresh/one.txt")
            try repository.write("two\n", to: "fresh/deeper/two.txt")
            return repository.root
        },

        .init("paths with spaces and glob characters") { repository in
            try repository.commit([
                "Preview Content/notes.md": "# Notes\n",
                "pages/[id].tsx": "export default 1\n",
                "pages/i.tsx": "export default 2\n"
            ])
            try repository.write("# Notes\n\nMore.\n", to: "Preview Content/notes.md")
            try repository.write("export default 3\n", to: "pages/[id].tsx")
            return repository.root
        },

        .init("a merge conflict") { repository in
            try repository.commit(["shared.txt": "base\n", "other.txt": "other\n"])
            try repository.git(["checkout", "-b", "side"])
            try repository.write("side\n", to: "shared.txt")
            try repository.git(["commit", "--all", "--message", "side"])
            try repository.git(["checkout", "main"])
            try repository.write("main\n", to: "shared.txt")
            try repository.git(["commit", "--all", "--message", "main"])
            // Expected to exit non-zero — that is what a conflict is.
            try? repository.git(["merge", "side"])
            return repository.root
        }
    ]

    // MARK: - Renames, and the moves git cannot pair on its own

    private static let moves: [Self] = [
        .init("a rename made with git mv") { repository in
            try repository.commit(["notes/client.md": String(repeating: "shared line\n", count: 20)])
            try repository.git(["mv", "notes/client.md", "docs-client.md"])
            return repository.root
        },

        .init("a rename made with git mv, then edited") { repository in
            let lines = (1...20).map { "line \($0)" }
            try repository.commit(["notes/client.md": lines.joined(separator: "\n") + "\n"])
            try repository.git(["mv", "notes/client.md", "docs-client.md"])
            try repository.write(
                (lines.dropLast() + ["line twenty CHANGED"]).joined(separator: "\n") + "\n",
                to: "docs-client.md"
            )
            return repository.root
        },

        .init("a move made with mv rather than git mv") { repository in
            try repository.commit(["notes/client.md": String(repeating: "shared line\n", count: 20)])
            try FileManager.default.createDirectory(
                at: repository.root.appending(path: "docs"),
                withIntermediateDirectories: true
            )
            try FileManager.default.moveItem(
                at: repository.root.appending(path: "notes/client.md"),
                to: repository.root.appending(path: "docs/client.md")
            )
            return repository.root
        },

        .init("a move made with mv, with edits") { repository in
            let lines = (1...20).map { "line \($0)" }
            try repository.commit(["notes/client.md": lines.joined(separator: "\n") + "\n"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "notes/client.md"))
            try repository.write(
                (lines.dropLast() + ["line twenty CHANGED"]).joined(separator: "\n") + "\n",
                to: "docs/client.md"
            )
            return repository.root
        },

        .init("two moves at once, one of them past recognition") { repository in
            try repository.commit([
                "a/one.md": (1...20).map { "one \($0)" }.joined(separator: "\n") + "\n",
                "a/two.md": (1...20).map { "two \($0)" }.joined(separator: "\n") + "\n"
            ])
            try FileManager.default.removeItem(at: repository.root.appending(path: "a"))
            try repository.write((1...20).map { "one \($0)" }.joined(separator: "\n") + "\n", to: "b/one.md")
            try repository.write(
                (1...20).map { "utterly different \($0)" }.joined(separator: "\n") + "\n",
                to: "b/two.md"
            )
            return repository.root
        },

        .init("a moved binary file") { repository in
            let bytes = Data((0...255).map { UInt8($0) } + (0...255).map { UInt8($0) })
            try repository.write("# Title\n", to: "README.md")
            try FileManager.default.createDirectory(
                at: repository.root.appending(path: "assets"),
                withIntermediateDirectories: true
            )
            try bytes.write(to: repository.root.appending(path: "assets/icon.bin"))
            try repository.git(["add", "--all"])
            try repository.git(["commit", "--message", "fixture"])
            try FileManager.default.createDirectory(
                at: repository.root.appending(path: "images"),
                withIntermediateDirectories: true
            )
            try FileManager.default.moveItem(
                at: repository.root.appending(path: "assets/icon.bin"),
                to: repository.root.appending(path: "images/icon.bin")
            )
            return repository.root
        }
    ]

    // MARK: - Files that are not plain text

    private static let specialFiles: [Self] = [
        .init("a binary file, tracked and untracked") { repository in
            let bytes = Data((0...255).map { UInt8($0) })
            try repository.write("# Title\n", to: "README.md")
            try bytes.write(to: repository.root.appending(path: "tracked.bin"))
            try repository.git(["add", "--all"])
            try repository.git(["commit", "--message", "fixture"])
            try (bytes + Data([0x00, 0x01])).write(to: repository.root.appending(path: "tracked.bin"))
            try bytes.write(to: repository.root.appending(path: "fresh.bin"))
            return repository.root
        },

        .init("a file replaced by a symlink") { repository in
            try repository.commit([
                "config.yml": "port: 8080\n",
                "shared/config.yml": "port: 9090\n",
                "other.txt": "other\n"
            ])
            try repository.write("other changed\n", to: "other.txt")
            try FileManager.default.removeItem(at: repository.root.appending(path: "config.yml"))
            try FileManager.default.createSymbolicLink(
                at: repository.root.appending(path: "config.yml"),
                withDestinationURL: repository.root.appending(path: "shared/config.yml")
            )
            return repository.root
        },

        .init("a symlink replaced by a file, and a fresh symlink") { repository in
            try repository.write("real\n", to: "real.txt")
            try FileManager.default.createDirectory(
                at: repository.root.appending(path: "links"),
                withIntermediateDirectories: true
            )
            try FileManager.default.createSymbolicLink(
                at: repository.root.appending(path: "links/alias"),
                withDestinationURL: URL(filePath: "../real.txt")
            )
            try repository.git(["add", "--all"])
            try repository.git(["commit", "--message", "fixture"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "links/alias"))
            try repository.write("no longer a link\n", to: "links/alias")
            try FileManager.default.createSymbolicLink(
                at: repository.root.appending(path: "links/new-alias"),
                withDestinationURL: URL(filePath: "../real.txt")
            )
            return repository.root
        },

        .init("a mode change with no content change") { repository in
            try repository.commit(["script.sh": "#!/bin/sh\necho hi\n", "other.txt": "other\n"])
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: repository.root.appending(path: "script.sh").path(percentEncoded: false)
            )
            return repository.root
        },

        .init("a file with no trailing newline, on both sides") { repository in
            try repository.commit(["a.txt": "one\ntwo", "b.txt": "one\ntwo\n"])
            try repository.write("one\nTWO", to: "a.txt")
            try repository.write("one\ntwo\nthree", to: "b.txt")
            try repository.write("fresh, unterminated", to: "c.txt")
            return repository.root
        },

        .init("an empty file added and a file emptied") { repository in
            try repository.commit(["emptied.txt": "content\n", "kept.txt": "kept\n"])
            try repository.write("", to: "emptied.txt")
            try repository.write("", to: "fresh.txt")
            return repository.root
        }
    ]

    // MARK: - What the index already holds

    private static let marks: [Self] = [
        .init("staged and unstaged changes to one file") { repository in
            try repository.commit(["tracked.txt": (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n"])
            var lines = (1...20).map { "line \($0)" }
            lines[2] = "line 3 staged"
            try repository.write(lines.joined(separator: "\n") + "\n", to: "tracked.txt")
            try repository.git(["add", "tracked.txt"])
            lines[14] = "line 15 unstaged"
            try repository.write(lines.joined(separator: "\n") + "\n", to: "tracked.txt")
            return repository.root
        },

        .init("a hunk the index holds only part of") { repository in
            try repository.commit(["tracked.txt": (1...12).map { "line \($0)" }.joined(separator: "\n") + "\n"])
            var lines = (1...12).map { "line \($0)" }
            lines[5] = "line 6 first"
            try repository.write(lines.joined(separator: "\n") + "\n", to: "tracked.txt")
            try repository.git(["add", "tracked.txt"])
            lines[6] = "line 7 second"
            try repository.write(lines.joined(separator: "\n") + "\n", to: "tracked.txt")
            return repository.root
        },

        .init("a fully staged file beside an untouched one") { repository in
            try repository.commit(["staged.txt": "one\ntwo\n", "clean.txt": "clean\n"])
            try repository.write("one\nTWO\n", to: "staged.txt")
            try repository.git(["add", "staged.txt"])
            return repository.root
        },

        .init("a file staged and then reverted on disk") { repository in
            try repository.commit(["kept.txt": "one\n", "reverted.txt": "one\n"])
            try repository.write("two\n", to: "reverted.txt")
            try repository.git(["add", "reverted.txt"])
            try repository.write("one\n", to: "reverted.txt")
            try repository.write("changed\n", to: "kept.txt")
            return repository.root
        },

        // MARK: - Index-only residue (issue #86)

        .init("a whole file staged then reverted, beside an ordinary edit") { repository in
            try repository.commit(["kept.txt": "one\n", "reverted.txt": (1...5).map { "line \($0)" }.joined(separator: "\n") + "\n"])
            try repository.write((1...5).map { $0 == 3 ? "STAGED" : "line \($0)" }.joined(separator: "\n") + "\n", to: "reverted.txt")
            try repository.git(["add", "reverted.txt"])
            try repository.write((1...5).map { "line \($0)" }.joined(separator: "\n") + "\n", to: "reverted.txt")
            try repository.write("changed\n", to: "kept.txt")
            return repository.root
        },

        .init("a file staged as new, then deleted from disk") { repository in
            try repository.commit(["kept.txt": "kept\n"])
            try repository.write("one\ntwo\nthree\n", to: "fresh.txt")
            try repository.git(["add", "fresh.txt"])
            try FileManager.default.removeItem(at: repository.root.appending(path: "fresh.txt"))
            return repository.root
        },

        .init("a file removed from the index but left on disk") { repository in
            try repository.commit(["secrets.env": "TOKEN=1\n", "kept.txt": "kept\n"])
            try repository.git(["rm", "--cached", "secrets.env"])
            return repository.root
        },

        .init("a staged rename with a further unstaged edit") { repository in
            let lines = (1...20).map { "line \($0)" }
            try repository.commit(["notes/client.md": lines.joined(separator: "\n") + "\n"])
            try repository.git(["mv", "notes/client.md", "docs-client.md"])
            try repository.write(
                (lines.dropFirst() + ["line twenty one"]).joined(separator: "\n") + "\n",
                to: "docs-client.md"
            )
            return repository.root
        }
    ]

    // MARK: - Where the review is opened, and what lies above it

    private static let discovery: [Self] = [
        .init("no commits yet") { repository in
            try repository.write("# New project\n", to: "README.md")
            try repository.write("print(\"hi\")\n", to: "Sources/main.swift")
            try repository.write("noise\n", to: "untracked/deep/file.txt")
            try repository.git(["add", "README.md"])
            return repository.root
        },

        .init("a subdirectory of the repository") { repository in
            try repository.commit(["root.txt": "root\n", "sub/tracked.txt": "tracked\n"])
            try repository.write("root changed\n", to: "root.txt")
            try repository.write("new\n", to: "sub/untracked.txt")
            try repository.write("also new\n", to: "root-untracked.txt")
            return repository.root.appending(path: "sub", directoryHint: .isDirectory)
        },

        .init("a linked worktree") { repository in
            try repository.commit(["README.md": "# Title\n", "src/app.txt": "one\ntwo\nthree\n"])
            try repository.git(["worktree", "add", "-b", "side", "checkouts/side"])
            let worktree = repository.root.appending(path: "checkouts/side", directoryHint: .isDirectory)
            try "one\nTWO\nthree\n".write(
                to: worktree.appending(path: "src/app.txt"),
                atomically: true,
                encoding: .utf8
            )
            try "fresh\n".write(to: worktree.appending(path: "added.txt"), atomically: true, encoding: .utf8)
            return worktree
        },

        .init("a submodule, dirty in the working tree") { repository in
            try makeSubmodule(in: repository)
            // Dirty rather than moved on: the parent's diff then has to say something about a path
            // it does not own, which is the case a naive port gets wrong.
            try repository.write("local edit\n", to: "vendor/lib/lib.txt")
            return repository.root
        },

        .init("a submodule moved on to another commit") { repository in
            try makeSubmodule(in: repository)
            let submodule = repository.root.appending(path: "vendor/lib", directoryHint: .isDirectory)
            try "second\n".write(to: submodule.appending(path: "lib.txt"), atomically: true, encoding: .utf8)
            try repository.git(["-C", submodule.path(percentEncoded: false), "add", "--all"])
            try repository.git(["-C", submodule.path(percentEncoded: false), "commit", "--message", "second"])
            return repository.root
        }
    ]

    /// A `file://` submodule needs the transport opening since git 2.38, and the source has to be a
    /// repository of its own — kept beside the fixture and ignored, so the only thing under review
    /// is the gitlink itself.
    ///
    /// Not private: the access model has to answer for a submodule git itself made, and building a
    /// second one would be building a different thing than the corpus reads.
    static func makeSubmodule(in repository: TemporaryRepository) throws {
        let origin = repository.root.appending(path: ".origin", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: origin, withIntermediateDirectories: true)
        let path = origin.path(percentEncoded: false)
        try repository.git(["-C", path, "-c", "init.templateDir=", "init", "--initial-branch", "main"])
        try repository.git(["-C", path, "config", "user.name", "CodeReview Tests"])
        try repository.git(["-C", path, "config", "user.email", "tests@example.com"])
        try repository.git(["-C", path, "config", "commit.gpgsign", "false"])
        try "upstream\n".write(to: origin.appending(path: "lib.txt"), atomically: true, encoding: .utf8)
        try repository.git(["-C", path, "add", "--all"])
        try repository.git(["-C", path, "commit", "--message", "upstream"])

        try repository.write(".origin/\n", to: ".gitignore")
        try repository.write("# Title\n", to: "README.md")
        try repository.git(["add", "--all"])
        try repository.git(["commit", "--message", "fixture"])
        try repository.git(["-c", "protocol.file.allow=always", "submodule", "add", path, "vendor/lib"])
        try repository.git(["commit", "--message", "add submodule"])
    }
}
